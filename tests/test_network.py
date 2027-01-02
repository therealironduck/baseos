"""End-to-end tests for pairing, signed messages and health checks."""
import time
from harness import source_at
from test_updates import DEVICES, MAIN, expect_revert, network, note

UNSIGNED = "5b70f7f"  # the last release without signatures
OPTIONAL = "2e5a996"  # signs messages, but also accepts unsigned ones

AUTH, NET = "src/lib/auth.lua", "src/lib/net.lua"


def devices(net): return (net.home(0) / "baseos/data/devices.tbl").read_text()


@network
def test_switch_from_optional_signatures(net):
    old = net.install(pair=[1, 2], files=source_at(OPTIONAL))
    new = net.github.push()
    net.type("update")
    net.wait("update of the paired devices", lambda: net.finished(new) and net.runs(new, [0, 1, 2]), 45)
    # The device nobody paired must not stop the others. It follows once it is paired.
    net.wait("unpaired status", lambda: "1 to pair" in net.screen(0))
    assert net.runs(old, [3])
    net.pair([3])
    net.wait("update of the last device", lambda: net.runs(new))
    net.type("rollback")
    net.wait("rollback", lambda: net.log().count(f"Finished {old[:7]}") and net.runs(old), 45)
    newer = net.github.push({MAIN: note("newer")})
    net.type("update")
    net.wait("second update", lambda: net.finished(newer) and net.runs(newer), 45)
    net.wait("devices still paired", lambda: all(net.paired(id) for id in DEVICES))
    # Devices from before several servers were possible learn which one they belong to.
    net.wait("known server", lambda: all('name = "Main"' in net.device(id) for id in DEVICES))


@network
def test_switch_from_unsigned_release(net):
    net.install(pair=False, files=source_at(UNSIGNED))
    new = net.github.push()
    net.type("update")
    net.wait("update from the unsigned release", lambda: net.finished(new) and net.runs(new), 45)
    net.pair()


@network
def test_release_that_signs_incorrectly(net):
    old = net.install()
    boots = net.boots(1)
    net.github.push({AUTH: lambda s: s.replace('return "{" ..', 'return "[" ..')})
    net.type("update")
    net.wait("server return", lambda: "server: no device can reach" in net.log() and net.finished(old) and net.runs(old))
    assert net.boots(1) == boots, "clients should not have restarted"


@network
def test_client_that_signs_incorrectly(net):
    expect_revert(net, {NET: lambda s: s.replace(
        'M.seal(message, "server", "server")', 'M.seal(message, "nobody", "server")')},
        "update failed: the server does not accept the key")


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
    # Without a signature, neither a known nor a new ID gets anywhere.
    net.lua(2, """
        for _, id in ipairs({ 1, 99 }) do
          peripheral.call("top", "transmit", 4210, 10000 + id, { p = "baseos", from = id, t = "hello", id = "x",
            body = { program = "client", label = "Hacked", version = ("a"):rep(40) } })
        end""")
    net.wait("visible stranger", lambda: "1 to pair" in net.screen(0))
    time.sleep(1)
    assert "offline" in net.screen(0) and "Hacked" not in devices(net), net.screen(0)
    net.turn_on(1)
    net.wait("return", lambda: net.paired(1))


@network
def test_fake_server(net):
    net.install(pair=[1, 2])
    boots = [net.boots(id) for id in (1, 3)]
    net.lua(0, "os.queueEvent('terminate')")
    net.wait("server gone", lambda: "OFFLINE" in net.screen(1))
    # Answers everything and offers an update, to a paired and to an unpaired device.
    asked = net.lua(2, """
        peripheral.call("top", "open", 4210)
        local timer, asked = os.startTimer(7), {}
        while true do
          local event, a, channel, reply, message = os.pullEvent()
          if event == "timer" and a == timer then break end
          if event == "modem_message" and channel == 4210 and message.from ~= 2 then
            asked[#asked + 1] = message.from .. message.t
            peripheral.call("top", "transmit", reply, 4210, { p = "baseos", from = 0, t = "reply", id = message.id,
              body = { paired = true, update = ("a"):rep(40), version = ("a"):rep(40), files = {} } })
          end
        end
        return table.concat(asked, " ")""", 15)
    assert "1hello" in asked and "3hello" in asked, asked
    assert "manifest" not in asked, "a device tried to install a fake update: " + asked
    assert "OFFLINE" in net.screen(1) and boots == [net.boots(id) for id in (1, 3)]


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
