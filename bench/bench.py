"""Test bench: a small BaseOS network in tmux, one emulated computer per pane.

Use it through the justfile. Commands: start, attach, stop. The commands `services` and
`computer <id>` are what runs inside the panes, `arrange` fits them to the terminal.
"""
import base64, fcntl, hashlib, json, os, shlex, shutil, signal, socketserver, subprocess, sys, termios, threading, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))
from harness import REPO, GitHub, craftos, source

SESSION = "baseos-bench"  # not "baseos", which people call their own session for this project
STATE = ROOT / ".bench"
RUN = STATE / "run"  # deleted on every start
COMPUTER, POCKET = (51, 19), (26, 20)
# id: (program, name, screen size)
DEVICES = {
    0: ("server", "Main", COMPUTER),
    1: ("client", "Farm", COMPUTER),
    2: ("client", "Doors", COMPUTER),
    3: ("pocket", "Pocket", POCKET),
}
# Panes in order, with their size. The emulator adds a status line below the screen.
PANES = {**{f"#{id} {program} {name}": (width, height + 1)
            for id, (program, name, (width, height)) in DEVICES.items()}, "services": (24, 5)}


def tmux(*args, check=True):
    return subprocess.run(["tmux", *map(str, args)], check=check, text=True, capture_output=True)


def hidden(*args):
    """The tmux server that runs the emulators, see tmux.conf."""
    return ["tmux", "-L", "baseos-bench", "-f", str(ROOT / "bench/tmux.conf"), *map(str, args)]


def home(id): return RUN / str(id) / "computer" / str(id)


def lock(kind):
    """Shared by everything in the panes, so a new bench can wait for the old one to end."""
    STATE.mkdir(exist_ok=True)
    file = open(STATE / "lock", "w")
    fcntl.flock(file, kind)
    return file


def say(text): print(time.strftime("%H:%M:%S ") + text, flush=True)


# Services: GitHub and the modem relay ---------------------------------------

class LiveGitHub(GitHub):
    """Always offers the working tree, uncommitted changes included, as the latest commit."""

    def __init__(self):
        self.lock = threading.Lock()
        super().__init__()

    def answer(self, path):
        if path.startswith((f"/repos/{REPO}/commits/", f"/{REPO}/main/")):
            with self.lock:
                if not self.head or self.commits[self.head] != source():
                    say(f"Offers {self.push()[:7]}")
        return super().answer(path)


class Relay(socketserver.StreamRequestHandler):
    """A minimal WebSocket server that passes every message on to all other computers."""
    clients, lock = set(), threading.Lock()

    def handle(self):
        key = b""
        while line := self.rfile.readline().strip():
            name, _, value = line.partition(b":")
            if name.lower() == b"sec-websocket-key": key = value.strip()
        accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                         b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        with self.lock: self.clients.add(self)
        try:
            self.receive()
        except (OSError, EOFError):
            pass  # the computer was turned off
        finally:
            with self.lock: self.clients.discard(self)

    def read(self, size):
        data = self.rfile.read(size)
        if len(data) < size: raise EOFError
        return data

    def receive(self):
        message = b""
        while True:
            first, second = self.read(2)
            size = second & 127
            if size > 125: size = int.from_bytes(self.read(2 if size == 126 else 8), "big")
            mask = self.read(4) if second & 128 else bytes(4)
            data = bytes(byte ^ mask[i % 4] for i, byte in enumerate(self.read(size)))
            kind = first & 15
            if kind == 8: return
            if kind == 9:
                with self.lock: self.send(10, data)
            if kind > 2: continue
            message += data
            if first & 128:
                with self.lock:
                    for client in self.clients - {self}:
                        try: client.send(2, message)
                        except OSError: pass  # its own thread removes it
                message = b""

    def send(self, kind, data):
        size = len(data)
        head = bytes([size]) if size < 126 else b"\x7e" + size.to_bytes(2, "big") if size < 65536 \
            else b"\x7f" + size.to_bytes(8, "big")
        self.wfile.write(bytes([128 | kind]) + head + data)


class RelayServer(socketserver.ThreadingTCPServer):
    daemon_threads = True


def services():
    """Also ends the emulators when the session is closed, however that happens."""
    for number in (signal.SIGHUP, signal.SIGTERM): signal.signal(number, lambda *_: sys.exit())
    try: serve()
    finally: subprocess.run(hidden("kill-server"), capture_output=True)


def serve():
    github, relay = LiveGitHub(), RelayServer(("127.0.0.1", 0), Relay)
    settings = {
        "baseos.repo": REPO, "baseos.api_url": github.url, "baseos.raw_url": github.url,
        "baseos.hello_secs": 3, "baseos.online_secs": 12,  # quicker feedback than in-game
    }
    for id, (program, name, _) in DEVICES.items():
        home(id).mkdir(parents=True)
        lua = ",".join(f"[{json.dumps(k)}]={json.dumps(v)}" for k, v in settings.items())
        (home(id) / ".settings").write_text("{" + lua + "}")
        (home(id) / "bench.json").write_text(json.dumps({
            "relay": f"ws://127.0.0.1:{relay.server_address[1]}/",
            "install": f"wget run {github.url}/{REPO}/main/install.lua {program} {name}",
        }))
    (RUN / "ready").touch()
    say("Services ready")
    relay.serve_forever()


# Computers ------------------------------------------------------------------

def wait_for(path):
    while not path.exists(): time.sleep(0.1)


def computer(id, binary, held):
    # Otherwise the terminal keeps Ctrl+Q (and Ctrl+S, which freezes the pane) for itself.
    subprocess.run(["stty", "-ixon"])
    wait_for(RUN / "ready")
    if id != 0:
        print("Waiting for the server to be installed...")
        wait_for(home(0) / "startup.lua")
    while True:
        code = subprocess.run([binary, "--cli", "--rom", RUN / "rom", "-d", RUN / str(id), "-i", str(id)],
                              pass_fds=[held.fileno()]).returncode
        termios.tcflush(sys.stdin, termios.TCIFLUSH)
        print("\033[2J\033[H" + ("This computer is off." if code == 0 else f"The emulator crashed ({code})."))
        input("Press Enter to turn it on. ")


# Session --------------------------------------------------------------------

def running(): return tmux("has-session", "-t", f"={SESSION}", check=False).returncode == 0


def stop():
    if running(): tmux("kill-session", "-t", f"={SESSION}")


def attach():
    if not running(): sys.exit("The test bench is not running. Start it with: just run")
    if not sys.stdout.isatty(): return print("Test bench is running. Open it with: just attach")
    command = "switch-client" if os.environ.get("TMUX") else "attach-session"
    os.execvp("tmux", ["tmux", command, "-t", f"={SESSION}"])


def paginate(width, height):
    """Spreads the panes over windows of at most this size: [[[pane, ...] per row] per window]."""
    pages, used = [], 0
    for name, (pane_width, pane_height) in PANES.items():
        row = pages[-1][-1] if pages else []
        if row and sum(PANES[other][0] + 1 for other in row) + pane_width <= width:
            row.append(name)
            continue
        needed = pane_height + 1  # its title
        if pages and used + needed <= height:
            pages[-1].append([name])
            used += needed
        else:
            pages.append([[name]])
            used = needed
    return pages


def layout(page):
    """tmux's description of a window: its size, and a layout with every pane at its exact size."""
    width = max(sum(PANES[name][0] + 1 for name in row) - 1 for row in page)
    rows, y = [], 0
    for row in page:
        # The first title takes a line of its row, the others replace the line between rows.
        height = max(PANES[name][1] for name in row) + (y == 0)
        cells, x = [], 0
        for name in row:
            cell = width - x if name == row[-1] else PANES[name][0]
            cells.append(f"{cell}x{height},{x},{y},0")
            x += cell + 1
        rows.append(cells[0] if len(cells) == 1 else f"{width}x{height},0,{y}{{{','.join(cells)}}}")
        y += height + 1
    height = y - 1
    text = rows[0] if len(rows) == 1 else f"{width}x{height},0,0[{','.join(rows)}]"
    checksum = 0
    for char in text.encode():
        checksum = ((checksum >> 1) + ((checksum & 1) << 15) + char) & 0xFFFF
    return width, height, f"{checksum:04x},{text}"


def arrange(size=None):
    """Fits the panes to the terminal. Runs whenever a terminal connects or changes its size."""
    with open(STATE / "arrange", "w") as file:
        fcntl.flock(file, fcntl.LOCK_EX)
        if not running(): return
        clients = tmux("list-clients", "-t", f"={SESSION}", "-F", "#{client_width} #{client_height}").stdout
        sizes = [tuple(map(int, line.split())) for line in clients.splitlines()] or [size]
        if sizes == [None]: return
        status = tmux("show-options", "-Av", "-t", f"={SESSION}:", "status").stdout.strip()
        lines = {"off": 0, "on": 1}.get(status) if not status.isdigit() else int(status)
        pages = paginate(min(w for w, _ in sizes), min(h for _, h in sizes) - lines)
        wanted = json.dumps(pages)
        if tmux("show-options", "-qv", "-t", f"={SESSION}:", "@pages").stdout.strip() == wanted: return

        listed = tmux("list-panes", "-s", "-t", f"={SESSION}", "-F",
                      "#{pane_id}|#{@device}|#{window_active}#{pane_active}").stdout.splitlines()
        panes, active = {}, None
        for pane, name, selected in (line.split("|") for line in listed):
            panes[name] = pane
            if selected == "11": active = pane
        if any(name not in panes for row in sum(pages, []) for name in row): return  # one was closed
        for pane in panes.values():
            if tmux("display-message", "-p", "-t", pane, "#{window_panes}").stdout.strip() != "1":
                tmux("break-pane", "-d", "-s", pane, "-t", f"={SESSION}:")
        for number, page in enumerate(pages):
            names = sum(page, [])
            first = panes[names[0]]
            tmux("resize-window", "-t", first, "-x", 500, "-y", 200)  # room to join
            for before, name in zip(names, names[1:]):
                tmux("join-pane", "-d", "-h", "-s", panes[name], "-t", panes[before])
            width, height, text = layout(page)
            tmux("resize-window", "-t", first, "-x", width, "-y", height)
            tmux("select-layout", "-t", first, text)
            tmux("rename-window", "-t", first, "computers" if len(names) > 1 else names[0].split()[-1])
            for option, value in (("pane-border-status", "top"), ("pane-border-format", " #{@device} "),
                                  ("fill-character", " ")):
                tmux("set-option", "-w", "-t", first, option, value)
            tmux("move-window", "-d", "-s", first, "-t", f"={SESSION}:{1000 + number}")
        tmux("move-window", "-r", "-t", f"={SESSION}:")
        if active:
            tmux("select-window", "-t", active)
            tmux("select-pane", "-t", active)
        tmux("set-option", "-t", f"={SESSION}:", "@pages", wanted)


def wait_for_old_bench():
    for _ in range(100):
        try: return lock(fcntl.LOCK_EX | fcntl.LOCK_NB).close()
        except BlockingIOError: time.sleep(0.1)
    sys.exit("An older test bench is still running. Close its tmux session and try again.")


def start():
    if os.environ.get("TMUX") and tmux("display-message", "-p", "#{session_name}").stdout.strip() == SESSION:
        sys.exit("This is the test bench itself. Run this from another session or terminal.")
    binary, rom = craftos()
    stop()
    wait_for_old_bench()
    shutil.rmtree(RUN, ignore_errors=True)
    shutil.copytree(rom, RUN / "rom")
    subprocess.run(["chmod", "-R", "u+w", RUN / "rom"], check=True)
    autorun = RUN / "rom/rom/autorun"
    autorun.mkdir(exist_ok=True)
    shutil.copy(ROOT / "bench/agent.lua", autorun)

    def inside(*args):
        return shlex.join([sys.executable, "-B", str(ROOT / "bench/bench.py"), *map(str, args)])

    for id, (_, _, (width, height)) in DEVICES.items():
        subprocess.run(hidden("new-session", "-d", "-s", f"computer-{id}", "-x", width, "-y", height + 1, "-c", ROOT,
                              inside("computer", id, binary)), check=True)
    commands = [*("TMUX= " + shlex.join(hidden("attach-session", "-t", f"computer-{id}")) for id in DEVICES),
                inside("services")]
    for name, command in zip(PANES, commands):
        create = ["new-window", "-d", "-t", f"={SESSION}:"] if name != next(iter(PANES)) \
            else ["new-session", "-d", "-s", SESSION, "-x", 103, "-y", 43]
        pane = tmux(*create, "-c", ROOT, "-P", "-F", "#{pane_id}", command).stdout.strip()
        tmux("set-option", "-p", "-t", pane, "@device", name)
    tmux("set-option", "-t", f"={SESSION}:", "mouse", "on")
    arrange(tuple(shutil.get_terminal_size((160, 50))))
    for event in ("client-attached", "client-resized", "client-session-changed"):
        tmux("set-hook", "-t", f"={SESSION}:", event, f"run-shell -b {shlex.quote(inside('arrange'))}")
    attach()


if __name__ == "__main__":
    if not shutil.which("tmux"): sys.exit("The test bench needs tmux.")
    command = sys.argv[1] if len(sys.argv) > 1 else "start"
    if command in ("services", "computer"):
        held = lock(fcntl.LOCK_SH)
        try: services() if command == "services" else computer(int(sys.argv[2]), sys.argv[3], held)
        except (KeyboardInterrupt, EOFError): pass
    elif command in ("start", "attach", "stop", "arrange"):
        {"start": start, "attach": attach, "stop": stop, "arrange": arrange}[command]()
    else:
        sys.exit(__doc__)
