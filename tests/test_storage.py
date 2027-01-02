"""End-to-end tests for stock rules, the storage computer and throughput."""
import json, re, time
from test_farms import FARM, choose, farms, open_farm, output, shows

STORAGE, OTHER = 2, 3
IRON, GOLD = "minecraft:iron_ingot", "minecraft:gold_ingot"
NAMES = {IRON: "Iron Ingot", GOLD: "Gold Ingot", "minecraft:iron_block": "Block of Iron"}


def storage(devices=None, **settings):
    devices = {FARM: "farm Mobs", STORAGE: "storage Vault", **(devices or {})}
    return lambda test: farms(test, devices, {f"baseos.{key}": value for key, value in settings.items()})


def stock(net, amounts, offline=False, id=STORAGE):
    """Sets what AE2 contains. Several variants of an item are a list."""
    items = "".join(f"[{json.dumps(item)}]={{{json.dumps(NAMES[item])},{str(count).strip('[]')}}}," for item, count in amounts.items())
    path = net.home(id) / "test/stock"
    path.with_suffix(".new").write_text(f"{{offline={str(offline).lower()},items={{{items}}}}}")
    path.with_suffix(".new").rename(path)


def prepare(net, amounts):
    net.install()
    stock(net, amounts)
    shows(net, STORAGE, "ERROR", "No ME Bridge attached")
    net.wait("alert", lambda: "Vault (#2): No ME Bridge attached" in net.log())
    net.lua(STORAGE, "testPlug('me_bridge_0', 'me_bridge')")
    shows(net, STORAGE, "READY")
    choose(net, FARM, "Output", "left")
    net.click(FARM, "TURN ON")
    net.wait("signal without a rule", lambda: output(net))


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


def add(net, id, text, result=None):
    find(net, id, "Add item")
    net.click(id, "Add item")
    shows(net, id, "SEARCH")
    net.type(text, id)
    if result: net.click(id, result)
    shows(net, id, "SETTINGS")


def amount(net, id, label, value, old):
    find(net, id, label)
    net.click(id, label)
    shows(net, id, "SAVE")
    net.enter(id, str(value), str(old))


def saved(net, text): return text in (net.home(FARM) / "baseos/data/settings.tbl").read_text()


@storage()
def test_stock_rule(net):
    prepare(net, {IRON: [30, 20], GOLD: 7, "minecraft:iron_block": 3})
    # Set up from the server, which searches through the farm.
    open_farm(net)
    find(net, 0, "Add item")
    net.click(0, "Add item")
    shows(net, 0, "SEARCH")
    net.type("IRON", 0)
    shows(net, 0, "Iron Ingot", "50", "Block of Iron", "3")
    assert "Gold" not in net.screen(0)
    net.click(0, "Iron Ingot")
    net.wait("rule", lambda: saved(net, IRON))
    amount(net, 0, "  Start below", 100, 1000)
    net.wait("start amount", lambda: saved(net, "start = 100,"))
    amount(net, 0, "  Stop at", 200, 2000)
    net.wait("stop amount", lambda: saved(net, "stop = 200,"))
    shows(net, FARM, "RUNNING", "Iron Ingot: 50 / 200")
    assert output(net)
    stock(net, {IRON: 150})
    shows(net, FARM, "150 / 200")
    assert output(net), "it must run until the upper amount"
    stock(net, {IRON: 200})
    shows(net, FARM, "WAITING", "starts below 100")
    net.wait("signal off", lambda: not output(net))
    stock(net, {IRON: 150})
    shows(net, FARM, "Iron Ingot: 150, starts")
    assert not output(net), "it must wait for the lower amount"
    # An item that is not in stock at all counts as zero. The server is not needed.
    net.lua(0, "os.queueEvent('terminate')")
    shows(net, FARM, "OFFLINE")
    stock(net, {})
    shows(net, FARM, "RUNNING", "Iron Ingot: 0 / 200")
    net.wait("signal", lambda: output(net))
    stock(net, {IRON: 150})
    shows(net, FARM, "150 / 200")
    boots = net.boots(FARM)
    net.lua(FARM, "_G.testReboot = true")
    net.wait("restart", lambda: net.boots(FARM) > boots)
    shows(net, FARM, "OFFLINE", "RUNNING", "150 / 200")
    assert output(net), "a restart must not change a running farm"
    # The storage computer forgets what is needed when it restarts.
    boots = net.boots(STORAGE)
    net.lua(STORAGE, "_G.testReboot = true")
    net.wait("restart of the storage", lambda: net.boots(STORAGE) > boots)
    stock(net, {IRON: 500})
    shows(net, FARM, "WAITING", "Iron Ingot: 500")


@storage(stock_secs=6)
def test_unknown_stock(net):
    prepare(net, {IRON: 50})
    add(net, FARM, "iron", "Iron Ingot")
    shows(net, FARM, "RUNNING", "50 / 2000")
    stock(net, {}, offline=True)
    shows(net, STORAGE, "AE2 is offline")
    shows(net, FARM, "50 / 2000")
    net.wait("stop", lambda: not output(net))
    shows(net, FARM, "WAITING", "AE2 is offline")
    net.wait("alert", lambda: "ALERT Mobs (#1): AE2 is offline" in net.log())
    find(net, FARM, "Stock unknown")
    choose(net, FARM, "Stock unknown", "stay as it was")
    net.wait("signal as before", lambda: output(net))
    choose(net, FARM, "Stock unknown", "stop")
    net.wait("signal off", lambda: not output(net))
    stock(net, {IRON: 60})
    scroll(net, FARM, -50)
    shows(net, FARM, "RUNNING", "60 / 2000")
    net.wait("recovery", lambda: "Mobs (#1) works again" in net.log() and "Vault (#2) works again" in net.log())
    net.turn_off(STORAGE)
    shows(net, FARM, "WAITING", "does not answer")
    net.turn_on(STORAGE)
    shows(net, FARM, "RUNNING", "60 / 2000")
    # A typing mistake in an ID must not look like an empty storage.
    add(net, FARM, "mod:nothing")
    scroll(net, FARM, -50)
    shows(net, FARM, "WAITING", "AE2 does not know mod:nothing")
    # Without a storage computer, nobody can add items.
    net.type("forget 2")
    shows(net, FARM, "There is no storage computer")
    find(net, FARM, "needs a storage computer")


@storage()
def test_several_items_and_throughput(net):
    prepare(net, {IRON: 5000, GOLD: 50})
    add(net, FARM, "iron_ingot", "Iron Ingot")
    shows(net, FARM, "WAITING", "Iron Ingot: 5000, starts below 1000")
    add(net, FARM, GOLD)
    scroll(net, FARM, -50)
    shows(net, FARM, "RUNNING", "Gold Ingot: 50 / 2000")
    find(net, FARM, "Run when")
    choose(net, FARM, "Run when", "all items are low")
    scroll(net, FARM, -50)
    shows(net, FARM, "WAITING", "Iron Ingot: 5000")
    net.lua(FARM, "testPlug('right', 'monitor', 29, 12)")
    stock(net, {IRON: 5000, GOLD: 150})
    def rate(): return net.lua(FARM, "return testMonitor('right')")
    net.wait("gain of the AE2 stock", lambda: re.search(r"AE2 \+\d{4}", rate()))
    shows(net, FARM, "AE2 stock change")
    # Only the first rule is removed, which leaves the gold.
    find(net, FARM, "  Remove")
    net.click(FARM, "  Remove")
    net.wait("one rule left", lambda: not saved(net, IRON) and saved(net, GOLD))
    scroll(net, FARM, -50)
    shows(net, FARM, "RUNNING", "Gold Ingot: 150")
    # A chest counts what goes in, and not what comes out.
    chest = net.home(FARM) / "test/chest"
    chest.write_text("100")
    net.lua(FARM, "testPlug('minecraft:chest_4', 'inventory')")
    find(net, FARM, "Measure")
    choose(net, FARM, "Measure", "chest 4")
    time.sleep(1)
    chest.write_text("150")
    net.wait("50 items in a minute", lambda: "3000 / h" in rate())
    chest.write_text("0")
    time.sleep(6)
    assert "AE2" not in rate() and "/ h" in rate()
    net.lua(FARM, "testPlug('minecraft:chest_4')")
    scroll(net, FARM, -50)
    shows(net, FARM, "RUNNING", "chest is missing")
    assert output(net)


@storage({OTHER: "client Doors"}, stock_secs=8)
def test_fake_stock(net):
    """Nobody without the key can change what a farm believes, or learn the key."""
    prepare(net, {IRON: 5000})
    net.lua(OTHER, """
        _G.heard = {}
        peripheral.call("top", "open", 60002) peripheral.call("top", "open", 10001) peripheral.call("top", "open", 10002)
        local pull = os.pullEventRaw
        _G.testHeard = function() return textutils.serialize(heard, { allow_repetitions = true }) end
        local queue = os.queueEvent
        function os.pullEventRaw(...)
          local event = table.pack(pull(...))
          if event[1] == "modem_message" and #heard < 200 then heard[#heard + 1] = event[5] end
          return table.unpack(event, 1, event.n)
        end""")
    # Both get a new key, which the spy can watch.
    old = (net.home(0) / "baseos/data/stock.tbl").read_text()
    net.type("forget 99")
    net.type("forget 3")
    key = lambda id: re.search(r'key = "(\w+)"', (net.home(id) / "baseos/data/stock.tbl").read_text())[1]
    net.wait("new key everywhere", lambda: key(0) not in old and key(0) == key(FARM) == key(STORAGE))
    add(net, FARM, IRON)
    shows(net, FARM, "WAITING", "Iron Ingot: 5000")
    fake = """
        for _, mac in ipairs({ false, ("a"):rep(64) }) do
          peripheral.call("top", "transmit", 60002, 10002, { p = "baseos", from = 2, t = "stock", to = "stock",
            time = os.epoch("utc"), mac = mac or nil, body = { items = { ["minecraft:iron_ingot"] = 0 }, names = {} } })
        end"""
    for _ in range(3): net.lua(OTHER, fake)
    time.sleep(2)
    assert "5000" in net.screen(FARM) and not output(net), net.screen(FARM)
    heard = net.lua(OTHER, "return testHeard()")
    assert key(0) not in heard and '"stock"' in heard, heard[:3000]
    # A repeated message is refused, so an old one cannot hide that the storage is gone.
    net.turn_off(STORAGE)
    for _ in range(12):
        net.lua(OTHER, 'for _, m in ipairs(heard) do if m.t == "stock" then peripheral.call("top", "transmit", 60002, 10002, m) end end')
        time.sleep(1)
    shows(net, FARM, "WAITING", "does not answer")


@storage({OTHER: "storage Spare"})
def test_second_storage_computer(net):
    prepare(net, {IRON: 50})
    shows(net, OTHER, "ERROR", "No ME Bridge")
    net.lua(OTHER, "testPlug('me_bridge_0', 'me_bridge')")
    shows(net, OTHER, "NOT USED", "#2 already reads the stock")
    add(net, FARM, IRON)
    shows(net, FARM, "RUNNING", "50 / 2000")
    # It takes over once the first one is gone for good.
    stock(net, {IRON: 70}, id=OTHER)
    net.turn_off(STORAGE)
    net.type("forget 2")
    shows(net, OTHER, "READY")
    shows(net, FARM, "RUNNING", "70 / 2000")
