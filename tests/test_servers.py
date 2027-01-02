"""End-to-end tests for several servers of different players next to each other."""
import re, time
from harness import Network

FARM, FRIEND, DOORS = 1, 2, 3


def servers(test):
    def run():
        net = Network({FARM: "farm Mobs", FRIEND: None, DOORS: None})
        try: test(net)
        finally: net.close()
    run.__name__, run.__module__ = test.__name__, test.__module__
    return run


def port(net, id):
    found = re.search(r"port = (\d+)", net.device(id))
    return found and int(found[1])


def shows(net, id, text, timeout=20): net.wait(f"'{text}' on screen {id}", lambda: text in net.screen(id), timeout)


def serves(net, id, number):
    net.wait(f"server {id} on port {number}", lambda: f"port {number} " in net.screen(id).split("\n")[0], 40)


def pair(net, id, server):
    net.wait(f"code of {id}", lambda: net.code(id), 30)
    time.sleep(1.5)  # the server hears the proof with the next report
    net.type(f"pair {id} {net.code(id)}", server)
    net.wait(f"pairing of {id}", lambda: not net.code(id) and "ONLINE" in net.screen(id))


def add_friend(net):
    net.setup(FRIEND, "server Friend")
    serves(net, FRIEND, 4211)


@servers
def test_server_setup(net):
    net.install()
    assert port(net, 0) == 4210
    net.setup(FRIEND, "")
    for question, answer in (("Type (", "server"), ("Name of your base", "Friend"),
                             ("Port (Enter for 4211)", "4210"), ("is used by Main", "4209"),
                             ("from 1 to 9999", "")):
        shows(net, FRIEND, question)
        net.type(answer, FRIEND) if answer else net.lua(FRIEND, "os.queueEvent('key', keys.enter, false)")
    serves(net, FRIEND, 4211)
    assert port(net, FRIEND) == 4211


@servers
def test_choosing_a_server(net):
    net.install()
    add_friend(net)
    net.setup(DOORS, "client Doors")
    shows(net, DOORS, "Number of your server")
    number = re.search(r"(\d+)  Friend \(#2\)", net.screen(DOORS))[1]
    assert "Main (#0)" in net.screen(DOORS)
    net.type(number, DOORS)
    pair(net, DOORS, FRIEND)
    shows(net, DOORS, "Friend")
    # Neither base sees the computers of the other one.
    assert "Doors" in net.screen(FRIEND) and "Mobs" not in net.screen(FRIEND), net.screen(FRIEND)
    assert "Mobs" in net.screen(0) and "Doors" not in net.screen(0), net.screen(0)
    # Installing again keeps server and pairing, unless another server is named.
    boots = net.boots(DOORS)
    net.setup(DOORS, "client Doors Main")
    net.wait("move", lambda: net.boots(DOORS) > boots + 1 and 'name = "Main"' in net.device(DOORS), 40)
    pair(net, DOORS, 0)
    shows(net, 0, "Doors")


@servers
def test_server_gets_a_new_port(net):
    net.install()
    add_friend(net)
    boots = net.boots(FARM)
    net.setup(0, "server Home 5000")
    serves(net, 0, 5000)
    net.wait("farm to follow", lambda: port(net, FARM) == 5000 and net.paired(FARM), 40)
    assert 'name = "Home"' in net.device(FARM) and net.boots(FARM) == boots
    # Both servers on the same port, for example because one was off during the setup of the other.
    net.lua(FRIEND, """
        local file = fs.open("/baseos/device.tbl", "r")
        local device = textutils.unserialize(file.readAll())
        file.close()
        device.port = 5000
        file = fs.open("/baseos/device.tbl", "w")
        file.write(textutils.serialize(device))
        file.close()
        _G.testReboot = true""")
    serves(net, FRIEND, 5000)
    time.sleep(4)
    assert net.paired(FARM) and not net.code(FARM) and "ONLINE" in net.screen(FARM), net.screen(FARM)
    assert "Mobs" not in net.screen(FRIEND), net.screen(FRIEND)
