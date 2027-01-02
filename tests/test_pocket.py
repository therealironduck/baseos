"""End-to-end tests for controlling farms from a pocket computer."""
import time
from test_farms import FARM, choose, farms, open_farm, output, shows

OTHER, POCKET = 2, 3


def pocket(test): return farms(test, {FARM: "farm Mobs", OTHER: "farm Apples", POCKET: "pocket Phone"})


def scroll(net, steps):
    net.lua(POCKET, f"os.queueEvent('mouse_scroll', {steps}, 5, 8)")
    time.sleep(0.3)


def open_list(net):
    shows(net, POCKET, "ONLINE", "FARMS")
    net.click(POCKET, "FARMS")
    shows(net, POCKET, "< BACK", "Mobs", "Apples")


@pocket
def test_pocket_controls_a_farm(net):
    net.install()
    shows(net, POCKET, "ONLINE", "All systems ready", "THIS COMPUTER")
    open_list(net)
    screen = net.screen(POCKET)
    assert screen.index("Apples") < screen.index("Mobs"), screen
    net.click(POCKET, "Mobs")
    shows(net, POCKET, "SETUP", "Output is not set")
    scroll(net, 8)
    choose(net, POCKET, "Output", "left")
    scroll(net, -30)
    net.click(POCKET, "TURN ON")
    net.wait("signal", lambda: output(net))
    shows(net, POCKET, "RUNNING", "TURN OFF")
    # The server shows the same farm at the same time. A refusal only concerns who asked.
    open_farm(net)
    scroll(net, 8)
    net.click(POCKET, "Name")
    shows(net, POCKET, "SAVE")
    net.enter(POCKET, " ", "Mobs")
    shows(net, POCKET, "must not be empty")
    assert "empty" not in net.screen(0), net.screen(0)
    net.click(POCKET, "CANCEL")
    net.click(FARM, "TURN OFF")
    scroll(net, -30)
    shows(net, POCKET, "OFF", "TURN ON")
    shows(net, 0, "TURN ON")
    # Problems come first in the list, with the reason.
    net.lua(FARM, "testPlug('redstone_relay_1', 'redstone_relay')")
    choose(net, FARM, "Output", "relay 1 top")
    net.lua(FARM, "testPlug('redstone_relay_1')")
    net.click(POCKET, "< BACK")
    shows(net, POCKET, "ERROR", "relay 1 is missing")
    screen = net.screen(POCKET)
    assert screen.index("Mobs") < screen.index("Apples"), screen
    net.click(POCKET, "< BACK")
    shows(net, POCKET, "1 problem")
    # Its own settings are still there.
    net.click(POCKET, "THIS COMPUTER")
    shows(net, POCKET, "SETTINGS", "Updates", "Version")


@pocket
def test_pocket_with_unreachable_devices(net):
    net.install()
    open_list(net)
    net.click(POCKET, "Mobs")
    shows(net, POCKET, "Output is not set")
    net.turn_off(FARM)
    shows(net, POCKET, "Not reachable")
    assert "TURN" not in net.screen(POCKET)
    net.click(POCKET, "< BACK")
    shows(net, POCKET, "OFFLINE")
    net.turn_on(FARM)
    net.wait("return", lambda: "OFFLINE" not in net.screen(POCKET), 20)
    net.click(POCKET, "Mobs")
    shows(net, POCKET, "Output is not set")
    boots = net.boots(0)
    net.lua(0, "os.queueEvent('terminate')")
    shows(net, POCKET, "The server does not")
    net.click(POCKET, "< BACK")
    shows(net, POCKET, "The server does not")
    net.click(POCKET, "< BACK")
    shows(net, POCKET, "OFFLINE", "Server:")
    net.lua(0, "_G.testReboot = true")
    net.wait("restart", lambda: net.boots(0) > boots)
    open_list(net)
    # A lost pocket computer is removed on the server.
    net.type("forget 3")
    net.wait("code", lambda: net.code(POCKET) is None and "FARMS" in net.screen(POCKET))
    shows(net, POCKET, "The server does not")
    net.click(POCKET, "< BACK")
    net.wait("code", lambda: net.code(POCKET))


SEND = """
    local root = "/baseos/releases/" .. textutils.unserialize(fs.open("/baseos/boot.tbl", "r").readAll()).active
    local env = setmetatable({}, { __index = _G })
    env.require, env.package = dofile("/rom/modules/main/cc/require.lua").make(env, root)
    local net = env.require("lib.net")
    net.setKey("server", %s and textutils.unserialize(fs.open("/baseos/data/key.tbl", "r").readAll()).key)
    net.toServer({ t = "relay", body = { to = %d, message = { t = "%s", body = { id = "x", key = "%s", value = %s } } } })
"""


@pocket
def test_who_may_control_farms(net):
    net.install()
    choose(net, FARM, "Output", "left")
    send = lambda id, signed, to=FARM, kind="set", key="enabled", value="true": \
        net.lua(id, SEND % (str(signed).lower(), to, kind, key, value))
    send(OTHER, True)             # another farm
    send(POCKET, False)           # somebody who pretends to be the pocket computer
    send(POCKET, True, to=POCKET, key="name", value="'Hacked'")  # not a farm
    send(POCKET, True, kind="poke")
    time.sleep(2)
    assert not output(net) and "Switched off" in net.screen(FARM), net.screen(FARM)
    assert "Hacked" not in net.screen(0)
    send(POCKET, True)            # the real one, to prove that the test sends correctly
    net.wait("signal", lambda: output(net))
