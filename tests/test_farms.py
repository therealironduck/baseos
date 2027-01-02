"""End-to-end tests for farms, their settings and controlling them from the server."""
import re, time
from harness import REPO, Network, source_at
from test_network import OPTIONAL, devices
from test_updates import MAIN, note

FARM, CLIENT = 1, 2
BACK = "\x1b"  # the arrow on the back button


def farms(test, devices=None, settings=None):
    def run():
        net = Network(devices or {FARM: "farm Mobs", CLIENT: "client Doors"}, settings)
        try: test(net)
        finally: net.close()
    run.__name__, run.__module__ = test.__name__, test.__module__
    return run


def output(net, side="left"): return net.lua(FARM, f"return redstone.getOutput('{side}')") == "true"


def shows(net, id, *texts):
    net.wait(f"{texts} on screen {id}", lambda: all(text in net.screen(id) for text in texts), 15)


def scroll(net, id, steps):
    net.lua(id, f"os.queueEvent('mouse_scroll', {steps}, 5, 8)")
    time.sleep(0.3)


def find(net, id, text):
    """Scrolls until a line of the settings is visible."""
    scroll(net, id, -50)
    for _ in range(12):
        if text in net.screen(id): return
        scroll(net, id, 3)
    raise AssertionError(f"no '{text}' on screen {id}:\n{net.screen(id)}")


def choose(net, id, label, option):
    """Picks an option of a setting, on whichever screen shows it. Scrolls back to the top."""
    label += "  "  # not the line that says what is missing
    find(net, id, label)
    net.click(id, label)
    shows(net, id, "CANCEL")
    net.click(id, f"  {option}")
    net.wait("choice", lambda: "CANCEL" not in net.screen(id))
    scroll(net, id, -50)


def open_farm(net, name="Mobs"):
    net.click(0, "FARMS")
    net.click(0, name)
    shows(net, 0, BACK, "SETTINGS")


@farms
def test_farm_controlled_at_the_computer(net):
    net.install()
    shows(net, FARM, "SETUP", "Output is not set")
    choose(net, FARM, "Output", "left")
    shows(net, FARM, "OFF", "Switched off")
    assert not output(net), "a new farm must start switched off"
    net.click(FARM, "TURN ON")
    shows(net, FARM, "RUNNING", "TURN OFF")
    net.wait("signal", lambda: output(net))
    net.click(FARM, "Inverted")
    net.wait("inverted signal", lambda: not output(net))
    choose(net, FARM, "Output", "right")
    net.click(FARM, "TURN OFF")
    net.wait("signal on the other side", lambda: output(net, "right"))
    assert not output(net), "the old side must be off"
    net.click(FARM, "TURN ON")
    net.wait("signal off", lambda: not output(net, "right"))

    boots = net.boots(FARM)
    net.click(FARM, "Inverted")
    net.wait("normal signal", lambda: output(net, "right"))
    net.reboot(FARM)
    net.wait("restart", lambda: net.boots(FARM) > boots)
    net.wait("signal after the restart", lambda: output(net, "right"))
    # Without a server, the farm runs on and can still be switched.
    net.lua(0, "os.queueEvent('terminate')")
    shows(net, FARM, "OFFLINE", "RUNNING")
    net.click(FARM, "TURN OFF")
    net.wait("signal off without a server", lambda: not output(net, "right"))


@farms
def test_farm_controlled_from_the_server(net):
    net.install()
    open_farm(net)
    choose(net, 0, "Output", "back")
    net.click(0, "TURN ON")
    shows(net, 0, "RUNNING", "TURN OFF")
    net.wait("signal", lambda: output(net, "back"))
    net.click(0, "Name")
    shows(net, 0, "SAVE")
    net.enter(0, "Wither farm", "Mobs")
    shows(net, 0, "Wither farm (#1)")
    shows(net, FARM, "Wither farm")
    assert net.lua(FARM, "return os.getComputerLabel()") == "Wither farm"
    # A change at the farm shows up on the server without doing anything there.
    net.click(FARM, "TURN OFF")
    shows(net, 0, " OFF ", "TURN ON")
    net.click(0, "Name")
    shows(net, 0, "SAVE")
    net.enter(0, " ", "Wither farm")
    shows(net, 0, "Name must not be empty")
    net.click(0, "CANCEL")
    choose(net, 0, "Updates", "ask first")
    net.wait("update setting", lambda: 'updates = "manual"' in devices(net))
    net.click(0, BACK)
    shows(net, 0, "Wither farm", "OFF", "Switched off")
    # Everything survives a restart of both.
    net.kill()
    net.start()
    net.wait("restart", lambda: net.boots(0) > 1 and net.boots(FARM) > 1, 40)
    net.click(0, "FARMS", 20)
    shows(net, 0, "Wither farm", "Switched off")
    # Programs without an on/off switch have settings, too.
    net.click(0, "DEVICES")
    net.click(0, "Doors")
    shows(net, 0, "Doors (#2)", "SETTINGS", "ABOUT", "Program")
    assert "TURN" not in net.screen(0)


@lambda test: farms(test, {FARM: "farm WitherSkeletonsNorthTower"})
def test_long_names(net):
    net.install()
    shows(net, 0, "WitherSkeletonsNorth")
    assert re.search(r"WitherSkeletons\w* +#1 ", net.screen(0)), net.screen(0)
    net.click(0, "FARMS")
    shows(net, 0, "SETUP")
    assert re.search(r"WitherSk\w* +SETUP ", net.screen(0)), net.screen(0)


@farms
def test_fake_commands(net):
    net.install()
    choose(net, FARM, "Output", "left")
    # Another computer pretends to be the server, without a signature and with a wrong one.
    net.lua(CLIENT, """
        for _, mac in ipairs({ false, ("a"):rep(64) }) do
          peripheral.call("top", "transmit", 10001, 4210, { p = "baseos", from = 0, t = "set", to = 1,
            time = os.epoch("utc"), mac = mac or nil, body = { id = 1, key = "enabled", value = true } })
        end""")
    # It also claims to be the farm, whose settings are open on the server.
    open_farm(net)
    net.lua(CLIENT, """
        peripheral.call("top", "transmit", 4210, 10001, { p = "baseos", from = 1, t = "panel",
          body = { panel = { name = "Hacked", info = { { "Hacked", "yes" } }, fields = {} } } })""")
    time.sleep(2)
    assert "Switched off" in net.screen(FARM) and not output(net), net.screen(FARM)
    assert "Hacked" not in net.screen(0), net.screen(0)


@farms
def test_unreachable_farm(net):
    net.install()
    open_farm(net)
    choose(net, 0, "Output", "left")
    net.turn_off(FARM)
    shows(net, 0, "Not reachable")
    assert "TURN" not in net.screen(0), net.screen(0)
    net.click(0, BACK)
    shows(net, 0, "OFFLINE", "Not reachable")
    net.click(0, "Mobs")
    shows(net, 0, "Not reachable", BACK)
    net.turn_on(FARM)
    shows(net, 0, "Switched off", "TURN ON")
    assert not output(net)


@farms
def test_pulses_and_relays(net):
    net.install()
    net.lua(FARM, "testPlug('redstone_relay_3', 'redstone_relay')")
    choose(net, FARM, "Output", "left")
    choose(net, FARM, "Output", "relay 3 top")
    choose(net, FARM, "Signal", "pulses")
    net.click(FARM, "Pulse on for")
    shows(net, FARM, "in s, from 0.1")
    net.enter(FARM, "0", "1")
    shows(net, FARM, "must be at least 0.1")
    net.enter(FARM, "0.5", "0")
    find(net, FARM, "Pulse off for")
    net.click(FARM, "Pulse off for")
    net.enter(FARM, "1", "10")
    scroll(net, FARM, -50)
    net.click(FARM, "TURN ON")
    log = net.home(FARM) / "test/relay.log"
    def changes(): return [line.split() for line in log.read_text().splitlines()] if log.exists() else []
    net.wait("several pulses", lambda: len(changes()) >= 9, 20)
    times = [(int(time), on == "true") for time, _, _, on in changes()][-7:]
    lengths = {True: [], False: []}
    for (start, on), (end, _) in zip(times, times[1:]): lengths[on].append(end - start)
    # Generous, because many emulators share this computer's processor.
    assert 300 < min(lengths[True]) and sorted(lengths[True])[1] < 900, lengths
    assert 800 < min(lengths[False]) and sorted(lengths[False])[1] < 1500, lengths
    assert {line[2] for line in changes()} == {"top"}

    net.lua(FARM, "testPlug('redstone_relay_3')")
    shows(net, FARM, "ERROR", "relay 3 is missing")
    net.wait("alert", lambda: "ALERT Mobs (#1): relay 3 is missing" in net.log())
    net.click(0, "FARMS")
    shows(net, 0, "ERROR")
    net.lua(FARM, "testPlug('redstone_relay_3', 'redstone_relay')")
    net.wait("recovery", lambda: "Mobs (#1) works again" in net.log())
    shows(net, FARM, "RUNNING")
    assert net.log().count("is missing") == 1, net.log()


@farms
def test_monitor(net):
    net.install()
    net.lua(FARM, "testPlug('right', 'monitor', 29, 12) testPlug('monitor_5', 'monitor', 18, 5)")
    def monitor(name="right"): return net.lua(FARM, f"return testMonitor('{name}')")
    net.wait("state on the monitor", lambda: "Mobs" in monitor() and "SETUP" in monitor())
    assert float(monitor().split("\n")[0]) > 1, "the text should be as large as possible: " + monitor()
    assert "Mobs" not in monitor("monitor_5"), "a monitor on the cable may belong to another farm"
    choose(net, FARM, "Output", "left")
    net.wait("new state", lambda: "OFF" in monitor() and "SETUP" not in monitor())
    open_farm(net)
    choose(net, 0, "Monitor", "monitor 5")
    net.wait("other monitor", lambda: "Switched off" in re.sub(r"\s+", " ", monitor("monitor_5")) and "Mobs" not in monitor())
    net.lua(FARM, "testPlug('monitor_5')")
    time.sleep(1)
    find(net, FARM, "(missing)")


@farms
def test_farm_updates_and_keeps_its_state(net):
    old = net.install()
    choose(net, FARM, "Output", "left")
    net.click(FARM, "TURN ON")
    net.wait("signal", lambda: output(net))
    new = net.github.push({MAIN: note("new")})
    net.type("update")
    net.wait("update", lambda: net.finished(new) and net.runs(new), 45)
    net.wait("signal after the update", lambda: output(net))
    shows(net, FARM, "RUNNING")
    broken = net.github.push({"src/programs/farm.lua": lambda s: 'error("farm boom")\n' + s})
    net.type("update")
    net.wait("return", lambda: "farm boom" in net.log() and net.finished(new) and net.runs(new) and net.log().count(f"Finished {new[:7]}") > 1, 45)
    net.wait("signal after the rollback", lambda: output(net))
    assert old != broken


@lambda test: farms(test, {FARM: "client Mobs", CLIENT: "client Doors"})
def test_client_becomes_a_farm(net):
    old = net.install(files=source_at(OPTIONAL))
    new = net.github.push()
    install = f"shell.run('wget run {net.github.url}/{REPO}/main/install.lua farm Sugar')"
    program = lambda: (net.home(CLIENT) / "baseos/device.tbl").read_text()
    # The server hands out its own version, which does not have farms yet.
    net.lua(CLIENT, install, 30)
    assert 'program = "client"' in program() and net.runs(old)
    net.type("update")
    net.wait("update", lambda: net.finished(new) and net.runs(new), 45)
    boots = net.boots(CLIENT)
    try: net.lua(CLIENT, install, 1)
    except AssertionError: pass  # it restarts instead of answering
    net.wait("restart as a farm", lambda: net.boots(CLIENT) > boots and 'program = "farm"' in program())
    net.click(0, "FARMS")
    shows(net, 0, "Sugar", "SETUP")
    assert not net.code(CLIENT), "it must stay paired"
