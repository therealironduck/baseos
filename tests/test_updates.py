"""End-to-end tests. Each one runs its own emulated network."""
import hashlib, hmac, re, time
from harness import Network, ROOT

DEVICES = {1: "client Farm", 2: "client Doors", 3: "pocket Pocket"}
CLIENT, MAIN, LINK = "src/programs/client.lua", "src/main.lua", "src/lib/link.lua"
SERVER, GITHUB = "src/programs/server.lua", "src/lib/github.lua"


def note(text): return lambda old: old + f"\n-- {text}\n"


def before_return(code):
    return lambda old: old.replace("return function(ctx, device)", "return function(ctx, device)\n" + code)


def network(test):
    def run():
        net = Network(DEVICES)
        try: test(net)
        finally: net.close()
    run.__name__, run.__module__ = test.__name__, test.__module__
    return run


def expect_revert(net, changes, message):
    """A broken release must return everyone to the old one, and a fix must then work."""
    old = net.install()
    bad = net.github.push(changes)
    boots = net.boots(2)
    net.type("update")
    net.wait("return to the old version", lambda: net.finished(old) and net.runs(old), 45)
    assert re.search(message, net.log()), net.log()
    assert net.boots(2) == boots, "the second client should never have received the broken release"
    # The server restarted during the revert and must still say what went wrong.
    net.wait("visible problem", lambda: f"Update {bad[:7]} failed, back on {old[:7]}" in net.screen(0))
    assert "update failed:" in net.screen(0), net.screen(0)
    net.type("update")
    net.wait("refusal", lambda: f"{bad[:7]} failed before" in net.log())
    fixed = net.github.push({MAIN: note("fixed")})
    net.type("update")
    net.wait("fixed release", lambda: net.finished(fixed) and net.runs(fixed), 45)
    net.wait("problem cleared", lambda: "All systems ready" in net.screen(0))


@network
def test_update_and_rollback(net):
    old = net.install()
    assert "ONLINE" in net.screen(1) and "Farm" in net.screen(0)
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("update", lambda: net.finished(new) and net.runs(new))
    net.type("update")
    net.wait("no second update", lambda: "Already up to date" in net.log())
    net.github.push()  # e.g. only the documentation changed
    net.github.push({MAIN: note("new")})
    boots = [net.boots(id) for id in net.ids]
    net.type("update")
    net.wait("no pointless update", lambda: "changes nothing for the computers" in net.log())
    assert boots == [net.boots(id) for id in net.ids], "nothing should have restarted"
    net.type("rollback")
    net.wait("rollback", lambda: net.finished(old) and net.runs(old))


@network
def test_update_after_long_uptime(net):
    # The old release's watchdog must not judge the new one while it shuts down.
    # Reboots take up to 1.6 seconds here, which makes that window large.
    old = net.install()
    time.sleep(12)
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("update", lambda: net.finished(new) and net.runs(new))
    assert "failed" not in net.log().replace("0 failed", ""), net.log()


@network
def test_client_crashes_on_start(net):
    expect_revert(net, {CLIENT: before_return('error("boom")')}, "update failed: .*boom")


@network
def test_client_cannot_receive_further_updates(net):
    # Starts and reports fine, but could never download anything again.
    expect_revert(net, {LINK: lambda s: s.replace(
        "local parts, received = {}, 0", 'local parts, received = {}, 0\n  error("updater broken", 0)')},
        "update failed: updater broken")


@network
def test_client_hangs(net):
    expect_revert(net, {CLIENT: before_return("while true do sleep(1) end")}, "did not report healthy|stopped responding")


@network
def test_server_crashes_on_start(net):
    old = net.install()
    boots = {id: net.boots(id) for id in DEVICES}
    net.github.push({SERVER: before_return('error("server boom")')})
    net.type("update")
    net.wait("server return", lambda: "server: " in net.log() and net.finished(old) and net.runs(old))
    assert "server boom" in net.log()
    assert boots == {id: net.boots(id) for id in DEVICES}, "clients should not have restarted"


@network
def test_server_cannot_reach_github_after_update(net):
    old = net.install()
    net.github.push({GITHUB: lambda s: s.replace('"/src/" .. path', '"/wrong/" .. path')})
    net.type("update")
    net.wait("server return", lambda: "server: not found" in net.log() and net.runs(old))


@network
def test_offline_device_catches_up(net):
    net.install()
    net.turn_off(2)
    net.wait("offline status", lambda: "offline" in net.screen(0))
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("update without it", lambda: net.finished(new) and net.runs(new, [0, 1, 3]))
    assert not net.runs(new, [2])
    net.turn_on(2)
    net.wait("catching up", lambda: net.runs(new))


@network
def test_bad_downloads_are_rejected(net):
    old = net.install()
    boots = [net.boots(id) for id in net.ids]
    net.github.push({CLIENT: lambda s: s + "\nthis is not lua"})
    net.type("update")
    net.wait("syntax error", lambda: "release rejected" in net.log())
    net.github.push({CLIENT: note("damaged")})
    net.github.damaged.add(CLIENT)
    net.type("update")
    net.wait("damaged file", lambda: "damaged download: programs/client.lua" in net.log())
    net.github.limited = True
    net.type("update")
    net.wait("request limit", lambda: "request limit" in net.log())
    assert net.runs(old) and boots == [net.boots(id) for id in net.ids], "nothing should have restarted"


@network
def test_manual_device_waits_for_approval(net):
    old = net.install()
    file = net.home(2) / "baseos/device.tbl"
    file.write_text(file.read_text().rstrip().removesuffix("}") + 'updates = "manual",\n}')
    net.reboot(2)
    net.wait("policy", lambda: 'updates = "manual"' in (net.home(0) / "baseos/data/devices.tbl").read_text())
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("others", lambda: net.finished(new) and net.runs(new, [0, 1, 3]))
    assert net.runs(old, [2]) and "approve?" in net.screen(0)
    net.type("approve 2")
    net.wait("approved update", lambda: net.runs(new))


@network
def test_crash_after_passing_the_trial(net):
    old = net.install()
    new = net.github.push({CLIENT: lambda s: s.replace(
        "parallel.waitForAny(", 'parallel.waitForAny(\n    function() '
        'repeat sleep(0.5) until not ctx.trial sleep(2) if device.label == "Farm" then error("late crash", 0) end '
        'while true do sleep(9) end end,')})
    net.type("update")
    net.wait("fallback after repeated crashes",
             lambda: "late crash" in net.log() and net.runs(old, [1]), 60)
    assert "Farm (#1) update failed" in net.log()


@network
def test_power_cut_during_update(net):
    net.install()
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("first device", lambda: net.boot(0).get("active") == new)
    net.kill()
    # Also simulate dying between the two steps of saving the boot state.
    state = net.home(2) / "baseos/boot.tbl"
    state.rename(state.with_name("boot.tbl.new"))
    net.start()
    net.wait("update completes", lambda: net.runs(new), 45)


@network
def test_devices_keep_running_without_server(net):
    net.install()
    boots = net.boots(1)
    net.lua(0, "os.queueEvent('terminate')")
    net.wait("offline display", lambda: "OFFLINE" in net.screen(1))
    time.sleep(12)
    assert net.boots(1) == boots, "a client restarted because the server was gone"


def test_logic():
    """Decisions with many devices and fake messages, and the hashes against Python's."""
    net = Network({})
    try:
        home = net.home(0)
        (home / "test/install").unlink()
        for path in (ROOT / "src").rglob("*.lua"):
            target = home / "src" / path.relative_to(ROOT / "src")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(path.read_bytes())
        (home / "logic.lua").write_bytes((ROOT / "tests/logic.lua").read_bytes())
        net.start()
        net.wait("boot", lambda: net.boots(0) > 0)
        result = net.lua(0, 'return dofile("/logic.lua")', 50)
        for line in result.splitlines():
            size, sha, sha256, mac = line.split()
            data = bytes((i * 7 + 3) % 256 for i in range(int(size)))
            assert hashlib.sha1(data).hexdigest() == sha, f"wrong SHA-1 for {size} bytes"
            assert hashlib.sha256(data).hexdigest() == sha256, f"wrong SHA-256 for {size} bytes"
            assert hmac.new(b"secret", data, "sha256").hexdigest() == mac, f"wrong HMAC for {size} bytes"
        assert len(result.splitlines()) > 5
    finally: net.close()
