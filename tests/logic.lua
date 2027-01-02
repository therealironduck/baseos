local env = setmetatable({}, { __index = _G })
env.require, env.package = require and require or nil, nil
env.require, env.package = dofile("/rom/modules/main/cc/require.lua").make(env, "/src")
local function module(path)
  return assert(loadfile("/src/" .. path, nil, env))()
end
local Rollout, sha1 = module("server/rollout.lua"), module("lib/sha1.lua")

local OLD, NEW = ("a"):rep(40), ("b"):rep(40)
local function setup(count)
  local world = { time = 1000000, logs = {}, version = {} }
  world.rollout = Rollout.new({
    now = function() return world.time end, version = OLD,
    config = { online_secs = 40, update_secs = 240, parallel_updates = 8 },
    log = function(_, text) world.logs[#world.logs + 1] = text end,
  })
  for id = 1, count do world.version[id] = OLD end
  function world.report(id, extra)
    local info = { program = id % 2 == 0 and "farm" or "door", version = world.version[id] }
    for key, value in pairs(extra or {}) do info[key] = value end
    return world.rollout:hello(id, info)
  end
  -- Every device reports once; devices named in `broken` fail to update.
  function world.round(broken)
    local offers = 0
    for id = 1, count do
      local offer = world.report(id)
      if offer then
        offers = offers + 1
        if broken and broken(id, offer) then
          world.report(id, { failed = { version = offer, code = "crash", reason = "boom", at = world.time } })
        else world.version[id] = offer end
      end
    end
    world.time = world.time + 10000
    world.rollout:tick()
    return offers
  end
  world.round()
  return world
end

-- 300 healthy devices: one per program first, then never more than 8 at a time.
local w = setup(300)
assert(w.rollout:start(NEW))
assert(w.round() == 0, "devices must wait for the server")
w.rollout:serverReady(NEW)
assert(w.round() == 2, "one device per program goes first")
local rounds = 0
repeat
  assert(w.round() <= 8, "too many updates at once")
  rounds = rounds + 1
until w.rollout.state.phase == "idle" or rounds > 100
for id = 1, 300 do assert(w.version[id] == NEW, "device left behind") end

-- A failing first device returns everyone, and the version is refused afterwards.
w = setup(300)
w.rollout:start(NEW) w.rollout:serverReady(NEW)
for _ = 1, 10 do w.round(function(_, v) return v == NEW end) end
assert(w.rollout.state.target == OLD and w.rollout.state.phase == "idle")
for id = 1, 300 do assert(w.version[id] == OLD) end
assert(not w.rollout:start(NEW), "a failed version must be refused")
assert(w.rollout:start(NEW, true), "force must allow it")

-- One defective device later on does not stop the others.
w = setup(300)
w.rollout:start(NEW) w.rollout:serverReady(NEW)
for _ = 1, 100 do w.round(function(id, v) return id == 200 and v == NEW end) end
assert(w.rollout.state.target == NEW and w.rollout.state.phase == "idle")
for id = 1, 300 do assert(w.version[id] == (id == 200 and OLD or NEW)) end

-- Many defective devices do.
w = setup(20)
w.rollout:start(NEW) w.rollout:serverReady(NEW)
for _ = 1, 60 do w.round(function(id, v) return id > 5 and v == NEW end) end
assert(w.rollout.state.target == OLD and w.rollout.state.phase == "idle")
for id = 1, 20 do assert(w.version[id] == OLD) end

-- A first device that disappears counts as a failure.
w = setup(2)
w.rollout:start(NEW) w.rollout:serverReady(NEW)
w.time = w.time + 250000
w.rollout:tick()
assert(w.rollout.state.target == OLD, "a vanished device must stop the rollout")

-- Devices that disappear and return.
local health = module("server/health.lua")
w = setup(3)
w.rollout.devices[3].program = "pocket"
local monitor = health.new({ now = w.rollout.now, config = { missing_secs = 120 }, log = w.rollout.log, rollout = w.rollout, isPaired = function(id) return id ~= 9 end })
local function logged(text)
  local count = 0
  for _, line in ipairs(w.logs) do if line:find(text, 1, true) then count = count + 1 end end
  return count
end
w.time = w.time + 100000 monitor:tick()
assert(logged("missing") == 0, "alert too early")
w.report(2)
w.time = w.time + 30000 monitor:tick() monitor:tick()
assert(logged("(#1) is missing") == 1 and logged("missing") == 1, "exactly one alert expected")
assert(w.rollout:describe(w.rollout.devices[1]) == "missing")
monitor = health.new({ now = w.rollout.now, config = { missing_secs = 120 }, log = w.rollout.log, rollout = w.rollout, isPaired = function(id) return id ~= 9 end })
w.time = w.time + 100000 monitor:tick()
assert(logged("missing") == 1, "a restarted server must wait, and not repeat alerts")
w.report(1) monitor:tick()
assert(logged("(#1) is back") == 1)
w.rollout.devices[1].timeout, w.rollout.devices[2].timeout = 5, 0
w.time = w.time + 10000 monitor:tick() monitor:tick()
assert(logged("(#1) is missing") == 2 and logged("is back") == 1, "own time limit")
w.time = w.time + 999000 monitor:tick()
assert(logged("(#2) is missing") == 0, "0 turns alerts off")
w.rollout.devices[9] = { program = "farm" }
w.time = w.time + 999000 monitor:tick()
assert(logged("(#9)") == 0, "unpaired devices cannot report and raise no alert")
assert(w.rollout:forget(1) and not w.rollout.devices[1] and not w.rollout:forget(1))

-- Signed messages.
local auth, sha256 = env.require("lib.auth"), env.require("lib.sha256")
local net = env.require("lib.net")
assert(auth.parseCode(" abcd-efgh ") == "ABCDEFGH" and not auth.parseCode("ABCD-EFG0") and not auth.parseCode("ABC"))
assert(auth.newCode() ~= auth.newCode() and auth.parseCode(auth.formatCode(auth.newCode())))
assert(auth.deriveKey(1, "ABCDEFGH") ~= auth.deriveKey(2, "ABCDEFGH"))
local realEpoch, now = os.epoch, os.epoch("utc") + 1000
os.epoch = function() return now end
local ok, err = pcall(function()
  -- This computer plays both sides: "server" is its key as a device, 7 the server's entry.
  local key = auth.deriveKey(7, "ABCDEFGH")
  net.setKey("server", key) net.setKey(7, key)
  local function sealed()
    now = now + 5
    return net.seal({ t = "hello", id = "x", body = { a = 1, list = { true, false, "b" } } }, "server", "server")
  end
  local function check(message, to)
    local _, trust = net.decode(message, to or "server", 7)
    return trust
  end
  local message = sealed()
  assert(check(message) == "signed", "a genuine message was refused")
  assert(check(message) == nil, "a repeated message was accepted")
  -- The test bench passes messages on as text.
  local text = textutils.serialize(sealed(), { compact = true, allow_repetitions = true })
  assert(check(textutils.unserialize(text)) == "signed", "the test bench would break signatures")
  message = sealed() message.body.a = 2
  assert(check(message) == "bad", "a changed message was accepted")
  message = sealed() message.time = message.time + 1
  assert(check(message) == "bad", "a changed time was accepted")
  assert(check(sealed(), 7) == "bad", "a message for somebody else was accepted")
  message = sealed() message.body.self = message.body
  assert(check(message) == "bad", "an endless message was accepted")
  message = sealed() message.mac = nil
  assert(check(message) == "none")
  local first, second = sealed(), sealed()
  assert(check(second) == "signed" and check(first) == nil, "an older message was accepted")
  message = sealed() now = now + 61000
  assert(check(message) == nil, "an outdated message was accepted")
  message = sealed() net.setKey(7, key)
  assert(check(message) == "signed")

  -- What a device accepts without a signature.
  local function received(body, kind) return (net.fromServer({ p = "baseos", from = 0, t = kind or "reply", id = "x", body = body })) end
  local answer = received({ paired = false, update = "abc" })
  assert(answer.body.paired == false and answer.body.update == nil, "only the request for a code may pass")
  assert(not received({ update = "abc" }) and not received({ paired = true }) and not received({}, "poke"))
  net.setKey("server", nil)
  assert(received({ files = {} }), "an unpaired device must be able to download")

  now = now - 3600000
  net.setKey("server", key)
  message = net.seal({ t = "hello" }, "server", "server")
  message.time = now message.mac = auth.signer(key)(message)
  assert(check(message) == "signed", "a clock set back must not lock devices out")
end)
os.epoch = realEpoch
assert(ok, err)

-- Settings.
local fields, outputs = env.require("lib.fields"), env.require("lib.outputs")
local number = { kind = "number", min = 0.5, max = 10 }
assert(fields.check(number, "2.5") == 2.5 and fields.check(number, 10) == 10)
for _, wrong in ipairs({ "", "abc", 0, 11, 0 / 0, math.huge, true, {} }) do
  assert(fields.check(number, wrong) == nil, "a wrong number was accepted: " .. tostring(wrong))
end
local text, choice = { kind = "text" }, { kind = "choice", options = { { "", "none" }, { "a", "A" } } }
assert(fields.check(text, "  Mob\nfarm ") == "Mob farm" and not fields.check(text, "  ") and not fields.check(text, ("x"):rep(31)))
assert(fields.check(choice, "") == "" and fields.check(choice, "a") == "a" and not fields.check(choice, "b"))
assert(fields.check({ kind = "switch" }, false) == false and fields.check({ kind = "switch" }, 1) == nil)
assert(fields.check({ kind = "future" }, 1) == nil)

-- Pulses: 1 s on, 3 s off, looked at every 50 ms.
local pulse, changes, last = {}, {}, false
for time = 0, 8000, 50 do
  local on = outputs.pulse(pulse, time, 1, 3)
  if on ~= last then changes[#changes + 1] = time last = on end
end
assert(table.concat(changes, " ") == "0 1000 4000 5000 8000", table.concat(changes, " "))

-- The settings screen in several sizes, with more rows than fit.
local Panel = env.require("lib.panel")
local entries = {}
for index = 1, 30 do entries[index] = { id = "f" .. index, kind = "number", label = "Setting number " .. index, value = index } end
entries[30].label = "Last"
entries[1] = { id = "long", kind = "choice", label = "Output", value = "x", options = { { "x", "a very long name of a relay somewhere" } } }
local description = { status = { text = "RUNNING", color = "good", reason = ("word "):rep(20) }, enabled = true,
  info = { { "Version", "abc" } }, fields = entries }
for _, size in ipairs({ { 51, 19 }, { 26, 20 }, { 18, 8 } }) do
  local width, height = table.unpack(size)
  local view = window.create(term.current(), 1, 1, width, height, false)
  local before, set = term.redirect(view), {}
  local panel = Panel.new(function(id, value) set[#set + 1] = id .. "=" .. tostring(value) end)
  local function draw() panel:draw(description, 1, 1, width, height) panel:showCursor() end
  local function click(text)
    for y = 1, height do
      local x = view.getLine(y):find(text, 1, true)
      if x then return panel:event("mouse_click", 1, x, y) end
    end
    error("no '" .. text .. "' at width " .. width)
  end
  draw()
  click("TURN OFF")
  assert(set[1] == "enabled=false", "the button must work at width " .. width)
  for _ = 1, 30 do panel:event("mouse_click", 1, width, height) draw() end
  click("Last") draw()
  assert(panel:isTyping(), "the last setting must be reachable with the arrows")
  panel:event("char", "5") draw()
  panel:event("key", keys.enter) draw()
  assert(set[2] == "f30=305", tostring(set[2]))
  panel:event("mouse_scroll", -100) draw()
  if width == 26 then assert(view.getLine(2):find("RUNNING.*TURN OFF"), view.getLine(2)) end
  term.redirect(before)
end

-- Controlling a device from the server.
local clock, sent = 0, {}
local remote = module("lib/remote.lua").new({ now = function() return clock end, send = function(id, m) sent[#sent + 1] = id .. m.t end })
remote:open(5)
assert(remote:state() == "loading" and remote:set("a", 1), "nothing may be sent before the device answered")
remote:receive(6, { panel = {} })
assert(remote:state() == "loading", "another device answered")
remote:receive(5, { panel = {} })
assert(remote:state() == "ready" and not remote:set("a", 1) and remote.pending)
remote:receive(5, { panel = {}, answer = { id = "99-1", problem = "no" } })
assert(remote.pending and not remote.notice, "the answer was meant for another screen")
remote:receive(5, { panel = {}, answer = { id = remote.pending.id, problem = "no" } })
assert(not remote.pending and remote.notice == "no")
remote:set("a", 2)
clock = 5000 remote:tick()
assert(not remote.pending and remote.notice, "a lost change must be reported")
clock = 8000 remote:tick()
assert(remote:state() == "silent" and remote:set("a", 1), "nothing may be sent to a device that is gone")
assert(table.concat(sent, " ") == "5watch 5set 5set 5watch 5watch", table.concat(sent, " "))

-- Stock rules.
local rules, Throughput = env.require("lib.rules"), env.require("lib.throughput")
local amounts, low = { a = 50, b = 500 }, {}
local list = { { type = "stock", item = "a", name = "A", start = 100, stop = 200 }, { type = "stock", item = "b", name = "B", start = 100, stop = 200 } }
local function evaluate(unknown, all)
  return rules.evaluate(list, { all = all, unknown = unknown or "stop", low = low, read = function(item)
    if type(amounts[item]) == "number" then return amounts[item] end
    return nil, "unknown", amounts[item] == "early"
  end })
end
assert(rules.evaluate({}, {}) == true, "without a rule, a farm is always wanted")
assert(evaluate() == true and evaluate("stop", true) == false)
amounts.a = 199 assert(evaluate() == true)
amounts.a = 200 assert(evaluate() == false)
amounts.a = 100 assert(evaluate() == false, "exactly the lower amount is enough")
amounts.a, amounts.b = 99, 99 assert(evaluate("stop", true) == true)
amounts.b = nil
local wanted, reason, alert = evaluate()
assert(wanted == false and reason == "unknown" and alert == "unknown", "any unknown amount stops the farm")
assert(evaluate("keep") == true and evaluate("run") == true)
amounts.b = "early"
wanted, reason, alert = evaluate()
assert(wanted == true and alert == nil, "right after a start, the farm continues as before")
list[2] = { type = "moonlight" }
wanted, reason, alert = evaluate()
assert(wanted == false and alert, "a rule from a later version counts as unknown")
assert(rules.guessName("minecraft:iron_ingot") == "Iron Ingot" and rules.guessName("a:b/big_gear") == "Big Gear")
assert(fields.isItem("minecraft:iron_ingot") and not fields.isItem("iron") and not fields.isItem("a:b c"))
assert(fields.amount(950) == "950" and fields.amount(12500) == "12500" and fields.amount(1300000) == "1.3M")
assert(not fields.check({ kind = "number", whole = true }, 1.5) and fields.check({ kind = "search" }, { search = " iron " }).search == "iron")
assert(not fields.check({ kind = "search" }, "iron") and not fields.check({ kind = "search" }, { search = {} }))

local rate = Throughput.new(0)
rate:add(1000, 50)
assert(rate:perHour(1000) == 3000, "the first minute counts as a whole one")
assert(rate:perHour(300000) == 600 and rate:perHour(700000) == 0)

-- The key that farms and the storage computer share.
local deviceKey, secret = auth.newKey(), auth.newKey()
local wrapped = auth.wrap(deviceKey, 5, secret)
assert(#secret == 64 and wrapped ~= secret and auth.wrap(deviceKey, 5, wrapped) == secret)
assert(auth.wrap(deviceKey, 6, secret) ~= wrapped and auth.wrap(auth.newKey(), 5, wrapped) ~= secret)
-- The tests above sent messages from the future.
os.epoch = function() return realEpoch("utc") + 120000 end
net.setGroupKey(secret)
local function grouped() return net.seal({ t = "stock", body = {} }, "stock", net.GROUP) end
local first, second = grouped(), grouped()
assert(net.fromGroup(first, "stock") and not net.fromGroup(first, "stock"), "a repeated message was accepted")
assert(not net.fromGroup(second, 7) and net.fromGroup(second, "stock"), "a message for somebody else was accepted")
first = grouped() first.body.x = 1
assert(not net.fromGroup(first, "stock"))
first = grouped() first.from = 99
assert(not net.fromGroup(first, "stock"), "the sender must be part of the signature")
net.setGroupKey(nil)
assert(not net.fromGroup(grouped(), "stock"))
os.epoch = realEpoch

-- Players, roles and rooms.
local Access = module("server/access.lua")
local time, notes = 1000, {}
local function openAccess()
  return Access.new({ path = "/access.tbl", now = function() return time end, log = function(_, line) notes[#notes + 1] = line end })
end
local access = openAccess()
assert(not access:hasPassword() and not access:isActive() and access:pocketRights(3, 1) == nil, "nothing is restricted at first")
access:setPassword("secret")
assert(access:checkPassword("secret") and not access:checkPassword("Secret") and not access:checkPassword(""))
local _, duck = access:add("players", "Duck")
local _, friend = access:add("players", "Friend")
local _, cellar = access:add("rooms", "Cellar")
assert(access:add("players", "duck") and access:add("players", "two words") and not access:rename("players", duck, "DUCK"))
assert(not access:isActive())
access:setAdmin(duck, true)
access:give(3, duck) access:give(4, friend) access:place(1, cellar)
assert(access:setAdmin(duck, false) and access:remove("players", duck), "the last admin has to stay")
local function may(pocket, device)
  local rights, text = access:pocketRights(pocket, device), ""
  for _, right in ipairs(Access.RIGHTS) do text = text .. (rights[right[1]] and right[1]:sub(1, 2) or "-") end
  return text
end
assert(may(3, 1) == "enswse" and may(3, 2) == "enswse" and may(4, 1) == "---" and may(5, 1) == "---")
local grants = access.data.players[friend].grants
grants[1] = { role = "r2" }
assert(may(4, 1) == "---", "a grant without a room allows nothing")
grants[1].room = cellar
assert(may(4, 1) == "ensw-" and may(4, 2) == "---", "a grant counts for its room only")
grants[2] = { role = "r1", room = Access.ALL, expires = 2000 }
assert(may(4, 1) == "ensw-" and may(4, 2) == "en--", "grants add up")
time = 2000
assert(may(4, 2) == "---", "a grant ends in time")
access:save()
access = openAccess()
grants = access.data.players[friend].grants
assert(may(4, 1) == "ensw-" and access:checkPassword("secret"), "everything survives a restart")
access:remove("roles", "r1")
assert(#grants == 1 and grants[1].role == "r2")
access:remove("rooms", cellar)
assert(#grants == 0 and next(access.data.places) == nil)
access:remove("players", friend)
assert(may(4, 1) == "---" and not access:owner(4))
access:forget(3)
assert(may(3, 1) == "---")
local broken = fs.open("/access.tbl", "w") broken.write("{ players = ") broken.close()
access = openAccess()
assert(access:hasPassword() and not access:checkPassword("") and may(3, 1) == "---", "a damaged file must not open everything")
fs.delete("/access.tbl")
assert(not openAccess():isActive())
local hidden = { kind = "secret", value = "secret" }
assert(fields.show(hidden) == "change" and not fields.check(hidden, "abc") and fields.check(hidden, " a b ") == " a b ")

local out = {}
local mac = sha256.hmac("secret")
for _, size in ipairs({ 0, 1, 55, 56, 63, 64, 65, 119, 120, 1000, 20000 }) do
  local bytes = {}
  for i = 0, size - 1 do bytes[i + 1] = string.char((i * 7 + 3) % 256) end
  local data = table.concat(bytes)
  out[#out + 1] = ("%d %s %s %s"):format(size, sha1.hex(data), sha256.hex(data), mac(data))
end
return table.concat(out, "\n")
