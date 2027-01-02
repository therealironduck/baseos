"""Runs a small network of BaseOS computers in CraftOS-PC against a fake GitHub."""
import ctypes, hashlib, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "test/baseos"


def craftos():
    binary = os.environ.get("CRAFTOS") or shutil.which("craftos")
    if not binary:
        raise SystemExit("CraftOS-PC not found. Use tests/run.sh, or set CRAFTOS to its path.")
    binary = Path(binary).resolve()
    rom = Path(os.environ.get("CRAFTOS_ROM", binary.parent.parent / "share/craftos"))
    return binary, rom


def die_with_parent():
    """Linux: stop the emulator if the test runner itself is killed."""
    ctypes.CDLL(None).prctl(1, signal.SIGKILL)


def source():
    """The files of a commit made from the working tree: {path: content}."""
    files = {"install.lua": (ROOT / "install.lua").read_bytes()}
    for path in sorted((ROOT / "src").rglob("*.lua")):
        files[str(path.relative_to(ROOT))] = path.read_bytes()
    return files


def source_at(commit):
    """The same for a real commit. It has to be part of the local Git history."""
    def git(*args): return subprocess.run(["git", "-C", ROOT, *args], check=True, capture_output=True).stdout
    names = git("ls-tree", "-r", "--name-only", commit, "install.lua", "src/").decode().splitlines()
    return {name: git("show", f"{commit}:{name}") for name in names}


class EmulatorCrash(Exception):
    """CraftOS-PC itself died or locked up, which says nothing about BaseOS."""


def lock_waits(pid):
    """The emulator's threads that wait for a lock, and what would change if they got it.

    Waiting Lua code never shows up here: it waits for events, with a timeout. Linux only.
    """
    waits = set()
    for task in Path(f"/proc/{pid}/task").glob("*"):
        try:
            call = (task / "syscall").read_text().split()
            switches = re.search(r"^voluntary_ctxt_switches:.*", (task / "status").read_text(), re.M)[0]
        except (OSError, TypeError): continue
        # futex(address, FUTEX_WAIT, value, no timeout), on x86-64 and ARM
        if call[0] in ("202", "98") and int(call[2], 16) & 0x7f == 0 and int(call[4], 16) == 0:
            waits.add((task.name, call[1], switches))
    return waits


class GitHub:
    """Serves commits the way api.github.com and raw.githubusercontent.com do."""

    def __init__(self):
        self.commits, self.head, self.damaged, self.limited = {}, None, set(), False
        github = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args): pass

            def do_GET(self):
                status, body = github.answer(self.path)
                self.send_response(status)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def push(self, changes=None, files=None):
        """Commit the current source, or `files`, with changes: {path: new text or function(old text)}."""
        files = dict(files or source())
        for path, change in (changes or {}).items():
            old = files.get(path, b"").decode()
            new = change(old) if callable(change) else change
            assert new != old, f"change to {path} had no effect"
            files[path] = new.encode()
        sha = hashlib.sha1(f"{len(self.commits)}".encode() + b"".join(files.values())).hexdigest()
        self.commits[sha] = files
        self.head = sha
        return sha

    def answer(self, path):
        path = path.split("?")[0]
        if path.startswith("/repos/") and self.limited:
            return 403, b"rate limit"
        if path == f"/repos/{REPO}/commits/main":
            return 200, self.head.encode()
        match = re.fullmatch(rf"/repos/{REPO}/git/trees/(\w+)", path)
        if match and match[1] in self.commits:
            tree = [{"path": name, "type": "blob", "size": len(data),
                     "sha": hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()}
                    for name, data in self.commits[match[1]].items()]
            return 200, json.dumps({"tree": tree, "truncated": False}).encode()
        match = re.fullmatch(rf"/{REPO}/(\w+)/(.+)", path)
        if match:
            data = self.commits.get(self.head if match[1] == "main" else match[1], {}).get(match[2])
            if data is not None:
                # Damage keeps the size and stays valid Lua, so only the checksum can notice.
                return 200, data.replace(b"-- ", b"--!", 1) if match[2] in self.damaged else data
        return 404, b"not found"


class Network:
    """Computer 0 is the server, the others are given as {id: 'program name'}. With None
    instead, a computer stays empty until setup() is called."""

    def __init__(self, devices, settings=None):
        self.github = GitHub()
        self.dir = Path(tempfile.mkdtemp(prefix="baseos-test-"))
        self.ids = [0, *(id for id, what in devices.items() if what)]
        binary, rom = craftos()
        shutil.copytree(rom, self.dir / "rom")
        subprocess.run(["chmod", "-R", "u+w", self.dir / "rom"], check=True)
        autorun = self.dir / "rom/rom/autorun"
        autorun.mkdir(exist_ok=True)
        shutil.copy(ROOT / "tests/agent.lua", autorun / "agent.lua")
        # Short, but in the real order: a silent device (up to 5.2 s between two signs of life
        # without a server) < hang < confirm. Tests that sleep must outlast confirm_secs.
        values = {
            "baseos.repo": REPO, "baseos.api_url": self.github.url, "baseos.raw_url": self.github.url,
            "baseos.hello_secs": 1, "baseos.online_secs": 8, "baseos.update_secs": 45, "baseos.missing_secs": 600,
            "baseos.stock_read_secs": 1,
            "baseos.confirm_secs": 10, "baseos.hang_secs": 8, "baseos.stable_secs": 10,
            "baseos.retry_secs": 0.5, **(settings or {}),
        }
        text = "{" + ",".join(f"[{json.dumps(k)}]={json.dumps(v)}" for k, v in values.items()) + "}"
        for id, what in {0: "server Main", **devices}.items():
            home = self.home(id)
            (home / "test").mkdir(parents=True)
            (home / ".settings").write_text(text)
            if what: self.prepare(id, what)
            if what and what.startswith("pocket"): (home / "test/pocket").touch()  # the size of its screen
        (self.home(0) / "test/computers").write_text(" ".join(map(str, devices)))
        self.binary, self.process = binary, None

    def start(self):
        (self.home(0) / "test/created").unlink(missing_ok=True)
        self.output = open(self.dir / "emulator.log", "wb")
        self.process = subprocess.Popen(
            [self.binary, "--headless", "--rom", self.dir / "rom", "-d", self.dir / "data"],
            stdout=subprocess.DEVNULL, stderr=self.output, start_new_session=True,
            # Many emulators at once use up the sound server's connections and then crash.
            env={**os.environ, "SDL_AUDIODRIVER": "dummy"},
            preexec_fn=die_with_parent)

    def kill(self):
        """A power cut: everything stops at once."""
        if self.process:
            try: os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError: pass
            self.process.wait()
            self.process = None

    def check_alive(self):
        if self.process and self.process.poll() is not None:
            log = (self.dir / "emulator.log").read_text(errors="replace")
            raise EmulatorCrash(log[:1500])

    def check_locked_up(self):
        """Computers sometimes wait for each other forever inside the emulator's modem code.
        Endless loops are not mistaken for it, the emulator stops those after 7 seconds."""
        if not self.process: return
        waits, end = lock_waits(self.process.pid), time.time() + 10
        while waits and time.time() < end:
            time.sleep(0.5)
            waits &= lock_waits(self.process.pid)
        if waits: raise EmulatorCrash("computers are locked up inside the emulator")

    def close(self):
        try:
            if isinstance(sys.exc_info()[1], AssertionError): self.check_locked_up()
        finally: self.stop()

    def stop(self):
        self.kill()
        self.github.server.shutdown()
        shutil.rmtree(self.dir, ignore_errors=True)

    def home(self, id): return self.dir / "data/computer" / str(id)

    def lua(self, id, code, timeout=10):
        folder = self.home(id) / "test"
        (folder / "out").unlink(missing_ok=True)
        (folder / "in.tmp").write_text(code)
        (folder / "in.tmp").rename(folder / "in.lua")
        end = time.time() + timeout
        while time.time() < end:
            try:
                kind, _, value = (folder / "out").read_text(errors="replace").partition(":")
                assert kind == "ok", value
                return value
            except FileNotFoundError:
                time.sleep(0.05)
        raise AssertionError(f"computer {id} did not answer")

    def type(self, text, id=0): self.lua(id, f"testType({json.dumps(text)})")

    def prepare(self, id, arguments):
        (self.home(id) / "test/install").write_text(f"wget run {self.github.url}/{REPO}/main/install.lua {arguments}")

    def setup(self, id, arguments):
        """Runs the installer on a computer, also if it already has BaseOS."""
        self.prepare(id, arguments)
        (self.home(id) / "startup.lua").unlink(missing_ok=True)
        self.lua(id, "_G.testReboot = true")

    def device(self, id):
        """What a computer knows about itself and its server."""
        try: return (self.home(id) / "baseos/device.tbl").read_text()
        except FileNotFoundError: return ""

    def click(self, id, text, timeout=10):
        """Clicks the first line of a screen that starts with this text, or else contains it."""
        def find():
            lines = list(enumerate(self.screen(id).split("\n"), 1))
            for y, line in sorted(lines, key=lambda entry: not entry[1].strip().startswith(text.strip())):
                if text in line:
                    self.lua(id, f"os.queueEvent('mouse_click', 1, {line.index(text) + 1}, {y})")
                    return True
        self.wait(f"'{text}' on screen {id}", find, timeout)

    def enter(self, id, text, old=""):
        """Replaces the text in an input field and saves it."""
        self.lua(id, f"for _ = 1, {len(old)} do os.queueEvent('key', keys.backspace, false) end testType({json.dumps(text)})")

    def screen(self, id): return self.lua(id, "return testScreen()")

    def reboot(self, id): self.lua(0, f"peripheral.call('computer_{id}', 'reboot')")

    def turn_off(self, id): self.lua(0, f"peripheral.call('computer_{id}', 'shutdown')")

    def turn_on(self, id): self.lua(0, f"periphemu.create({id}, 'computer')")

    def boots(self, id):
        try: return len((self.home(id) / "test/booted").read_text().splitlines())
        except FileNotFoundError: return 0

    def boot(self, id):
        """The boot loader's state: active version, and whether it is on trial."""
        try: text = (self.home(id) / "baseos/boot.tbl").read_text()
        except FileNotFoundError: return {}
        found = re.search(r'\bactive = "(\w+)"', text)
        return {"active": found and found[1], "trial": "trial = true" in text, "text": text}

    def runs(self, version, ids=None):
        return all(b.get("active") == version and not b["trial"]
                   for b in map(self.boot, self.ids if ids is None else ids))

    def log(self):
        try: return (self.home(0) / "baseos/data/server.log").read_text(errors="replace")
        except FileNotFoundError: return ""

    def wait(self, what, condition, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if condition(): return
            self.check_alive()
            time.sleep(0.2)
        states = "\n".join(f"  #{id}: {self.boot(id)}" for id in self.ids)
        screens = ""
        for id in self.ids:
            try: screens += f"\n--- screen {id}\n" + self.lua(id, "return testScreen()", 2)
            except AssertionError: pass
        raise AssertionError(f"timed out: {what}\n{states}\nserver log:\n{self.log()}{screens}")

    def code(self, id):
        """The pairing code a device shows, or None."""
        found = re.search(rf"pair {id} (\S+)", self.screen(id))
        return found and found[1]

    def paired(self, id):
        # Older releases, which some tests start with, show the ID at the start of the line.
        return re.search(rf"(^ | #){id} .* (ok|error)\b", self.screen(0), re.M)

    def pair(self, ids=None):
        for id in ids or self.ids[1:]:
            self.wait(f"pairing code of {id}", lambda: self.code(id))
            done = self.log().count(f"(#{id}) is paired")
            self.type(f"pair {id} {self.code(id)}")
            self.wait(f"pairing of {id}", lambda: self.log().count(f"(#{id}) is paired") > done)
            self.wait(f"{id} to use its key", lambda: not self.code(id) and self.paired(id))

    def install(self, pair=True, files=None):
        """Start all computers and let the real installer set them up. `pair` may be a list of IDs."""
        version = self.github.push(files=files)
        self.start()
        self.wait("installation", lambda: self.runs(version), 40)
        if pair: self.pair(None if pair is True else pair)
        # Current releases only count paired devices as connected.
        if pair is True or files:
            self.wait("all devices connected",
                      lambda: self.log().count("connected for the first time") == len(self.ids) - 1)
        return version

    def finished(self, version): return f"Finished {version[:7]}" in self.log()
