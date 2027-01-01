"""End-to-end tests for pairing, signed messages and health checks."""
import time
from harness import source_at
from test_updates import DEVICES, MAIN, network, note

UNSIGNED = "5b70f7f"  # the last release without signatures


def devices(net): return (net.home(0) / "baseos/data/devices.tbl").read_text()


@network
def test_switch_from_unsigned_release(net):
    old = net.install(pair=False, files=source_at(UNSIGNED))
    new = net.github.push()
    net.type("update")
    net.wait("update from the unsigned release", lambda: net.finished(new) and net.runs(new), 45)
    net.pair()
    # Paired devices can go back to a release that knows nothing about signatures, and return.
    net.type("rollback")
    net.wait("rollback", lambda: net.finished(old) and net.runs(old), 45)
    newer = net.github.push({MAIN: note("newer")})
    net.type("update")
    net.wait("second update", lambda: net.finished(newer) and net.runs(newer), 45)
    net.wait("devices still paired", lambda: all(net.paired(id) for id in DEVICES))
    assert not any(net.code(id) for id in DEVICES)


@network
def test_pairing(net):
    net.install(pair=False)
    net.wait("unpaired status", lambda: net.screen(0).count("unpaired") == 3)
    net.wait("code", lambda: net.code(1))
    code = net.code(1)
    wrong = code.translate(str.maketrans("23456789", "34567892")) if any(c.isdigit() for c in code) \
        else ("B" if code[0] == "A" else "A") + code[1:]
    time.sleep(2)
    net.type(f"pair 1 {wrong}")
    net.wait("refusal", lambda: "Wrong code" in net.log())
    net.type("pair 9 ABCD-EFGH")
    net.wait("unknown computer", lambda: "#9 is not waiting" in net.log())
    net.reboot(1)
    time.sleep(3)
    net.wait("the same code after a restart", lambda: net.code(1) == code)
    net.pair([1])
    secret = (net.home(1) / "baseos/data/key.tbl").read_text()
    assert code.replace("-", "") not in secret and "key" in secret
    net.kill()
    net.start()
    net.wait("still paired after restarts", lambda: net.boots(0) > 1 and net.paired(1), 40)
    # A forgotten device, or a server that lost its keys, starts over with a new code.
    net.type("forget 1")
    net.wait("new code", lambda: net.code(1) and net.code(1) != code)
    net.pair([1])


@network
def test_fake_and_repeated_messages(net):
    net.install()
    recorded = net.lua(2, """
        peripheral.call("top", "open", 4210)
        while true do
          local _, _, channel, _, message = os.pullEvent("modem_message")
          if channel == 4210 and message.from == 1 and message.t == "hello" then
            peripheral.call("top", "close", 4210)
            _G.recorded = message
            return message.mac
          end
        end""")
    assert len(recorded) == 64
    net.turn_off(1)
    net.wait("offline", lambda: "offline" in net.screen(0))
    send = 'peripheral.call("top", "transmit", 4210, 10001, recorded)'
    net.lua(2, send)
    net.lua(2, f'recorded.time, recorded.body.label = os.epoch("utc"), "Hacked" {send}')
    time.sleep(2)
    assert "offline" in net.screen(0) and "Hacked" not in devices(net), net.screen(0)
    # The same for a device: a fake server must not be able to wake or update it.
    net.lua(2, """
        for _ = 1, 20 do
          peripheral.call("top", "transmit", 10003, 4210, { p = "baseos", from = 0, t = "poke",
            to = 3, time = os.epoch("utc"), mac = ("0"):rep(64) })
        end""")
    net.turn_on(1)
    net.wait("return", lambda: net.paired(1))
    assert net.paired(3)


@network
def test_missing_device(net):
    net.install()
    net.type("timeout 1 10")
    net.wait("time limit", lambda: "missing after 10 s" in net.log())
    net.turn_off(1)
    net.wait("alert", lambda: "Farm (#1) is missing" in net.log() and "missing" in net.screen(0))
    net.turn_on(1)
    net.wait("return", lambda: "Farm (#1) is back" in net.log() and net.paired(1))
    assert net.log().count("is missing") == 1, net.log()
    net.turn_off(2)
    net.wait("offline", lambda: "offline" in net.screen(0))
    net.type("forget 2")
    net.wait("removal", lambda: "Forgot Doors (#2)" in net.log() and "Doors" not in devices(net))
