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

local out = {}
for _, size in ipairs({ 0, 1, 55, 56, 63, 64, 65, 119, 120, 1000, 20000 }) do
  local bytes = {}
  for i = 0, size - 1 do bytes[i + 1] = string.char((i * 7 + 3) % 256) end
  out[#out + 1] = size .. " " .. sha1.hex(table.concat(bytes))
end
return table.concat(out, "\n")
