"""End-to-end tests for the admin password, players, roles and rooms."""
import time
from test_farms import BACK, FARM, farms, find, output, scroll, shows
from test_pocket import OTHER, POCKET, SEND, open_list

PASSWORD = "correct horse"


def secure(net):
    """Sets a password and the first admin. Leaves the ACCESS screen open."""
    net.click(0, "ACCESS")
    shows(net, 0, "NOTHING IS LOCKED")
    net.click(0, "Admin password")
    shows(net, 0, "SAVE")
    net.type(PASSWORD)
    shows(net, 0, "ONE MORE STEP")
    net.click(0, "Your Minecraft name")
    shows(net, 0, "SAVE")
    net.type("Duck")
    shows(net, 0, "PLAYERS", "Duck", "admin >")


def add(net, label, name):
    """Adds a player, role or room, whose page then opens."""
    find(net, 0, label)
    net.click(0, label)
    shows(net, 0, "SAVE")
    net.type(name)
    shows(net, 0, f"{BACK}", name, "Name")


def pick(net, label, option, id=0):
    label += "  "  # not the line that says what is missing
    find(net, id, label)
    net.click(id, label)
    shows(net, id, "CANCEL", option)
    net.click(id, option)
    net.wait("choice", lambda: "CANCEL" not in net.screen(id))


def unlocked(net): return "LOCK" in net.screen(0)


@lambda test: farms(test, settings={"baseos.lock_secs": 8})
def test_admin_password(net):
    net.install()
    secure(net)
    assert PASSWORD not in (net.home(0) / "baseos/data/access.tbl").read_text()
    net.click(0, "LOCK")
    shows(net, 0, "Locked. Type the password", "Mobs")
    # Locked: no settings, no commands, no shell.
    net.click(0, "Mobs")
    time.sleep(0.5)
    assert BACK not in net.screen(0), net.screen(0)
    net.click(0, "ACCESS")
    time.sleep(0.5)
    assert BACK not in net.screen(0), net.screen(0)
    net.type("forget 1")
    net.wait("refusal", lambda: "Wrong admin password" in net.log())
    assert "Forgot" not in net.log() and not unlocked(net)
    net.lua(0, "os.queueEvent('terminate')")
    time.sleep(1)
    shows(net, 0, "Locked. Type the password")
    # The input is hidden while somebody types the password.
    net.lua(0, "os.queueEvent('paste', 'correct')")
    shows(net, 0, "> *******")
    assert "correct" not in net.screen(0), net.screen(0)
    net.type(PASSWORD[len("correct"):])
    net.wait("unlocked screen", lambda: unlocked(net))
    net.click(0, "Mobs")
    shows(net, 0, BACK, "SETTINGS")
    # It locks by itself, and after a restart.
    net.wait("automatic lock", lambda: "Locked" in net.screen(0) and BACK not in net.screen(0), 20)
    net.type(PASSWORD)
    net.wait("unlocked screen", lambda: unlocked(net))
    boots = net.boots(0)
    net.lua(0, "_G.testReboot = true")
    net.wait("restart", lambda: net.boots(0) > boots)
    shows(net, 0, "Locked. Type the password")
    net.type(PASSWORD)
    net.wait("unlocked screen", lambda: unlocked(net))
    net.lua(0, "os.queueEvent('terminate')")
    shows(net, 0, "BaseOS stopped")


@lambda test: farms(test, {FARM: "farm Mobs", OTHER: "farm Apples", POCKET: "pocket Phone"})
def test_rights_of_a_pocket_computer(net):
    def send(key, value, to=FARM): net.lua(POCKET, SEND % ("true", to, "set", key, value))
    net.install()
    secure(net)
    shows(net, POCKET, "Belongs to nobody yet")
    send("output", "'left'")
    send("enabled", "true")
    time.sleep(2)
    assert "Output is not set" in net.screen(FARM), net.screen(FARM)

    # A player who may only switch the farms of one room.
    add(net, "Add room", "Cellar")
    net.click(0, BACK)
    add(net, "Add player", "Friend")
    pick(net, "Add role", "Member")
    shows(net, 0, "choose a room")
    pick(net, "Room", "Cellar")
    net.click(0, BACK)
    shows(net, 0, "Member", "Cellar >")
    net.click(0, BACK)
    pick(net, "Phone #3", "Friend")
    net.click(0, BACK)
    net.click(0, "Mobs")
    shows(net, 0, "Mobs (#1)", "SETUP")
    pick(net, "Output", "left")
    pick(net, "Room", "Cellar")
    shows(net, POCKET, "Belongs to Friend")
    open_list(net)
    net.click(POCKET, "Mobs")
    shows(net, POCKET, "TURN ON", "You may not change")
    net.click(POCKET, "TURN ON")
    net.wait("signal", lambda: output(net))
    send("name", "'Hacked'")
    send("enabled", "true", to=OTHER)
    net.click(POCKET, BACK)
    net.click(POCKET, "Apples")
    shows(net, POCKET, "SETUP", "You may not switch")
    assert "TURN" not in net.screen(POCKET), net.screen(POCKET)
    assert "Hacked" not in net.screen(FARM) and "TURN ON" in net.screen(OTHER)

    # Roles and grants change what is possible at once, for everybody who has them.
    net.click(0, BACK)
    net.click(0, "ACCESS")
    shows(net, 0, "PLAYERS")
    find(net, 0, "Member")
    net.click(0, "Member")
    shows(net, 0, "Change settings")
    net.click(0, "Change settings")
    net.click(POCKET, BACK)
    net.click(POCKET, "Mobs")
    shows(net, POCKET, "TURN OFF")
    net.wait("new right", lambda: "You may not" not in net.screen(POCKET))
    send("name", "'Zombies'")
    shows(net, FARM, "Zombies")
    net.click(0, BACK)
    scroll(net, 0, -50)
    net.click(0, "Friend")
    shows(net, 0, "Admin", "Member")
    pick(net, "Remove player", "Yes, remove it")
    shows(net, 0, "POCKETS WITHOUT")
    shows(net, POCKET, "You may not switch")
    send("enabled", "false")
    time.sleep(2)
    assert output(net), "a removed player must not control anything"
