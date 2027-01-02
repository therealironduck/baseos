-- Runs before BaseOS on every emulated computer. It attaches the modem, starts the
-- real /startup.lua and lets the test runner execute code or read the screen.
if not periphemu then return end
local id = os.getComputerID()
fs.makeDir("/test")
if not fs.exists("/test/nomodem") then pcall(periphemu.create, "top", "modem") end
if id == 0 and fs.exists("/test/computers") and not fs.exists("/test/created") then
  fs.open("/test/created", "w").close()
  local file = fs.open("/test/computers", "r")
  local others = file.readAll()
  file.close()
  -- CraftOS-PC can crash when several computers start at the same instant.
  for other in others:gmatch("%d+") do
    sleep(0.3)
    pcall(periphemu.create, tonumber(other), "computer")
  end
end

-- For the same reason, every computer only reboots in its own time slot.
local reboot = os.reboot
function os.reboot()
  while math.floor(os.epoch("utc") / 400) % 4 ~= id % 4 do
    local timer = os.startTimer(0.05)
    repeat local event, a = os.pullEventRaw() until event == "timer" and a == timer
  end
  reboot()
end

local width, height = term.getSize()
if fs.exists("/test/pocket") then width, height = 26, 20 end
local screen = window.create(term.current(), 1, 1, width, height, true)

function _G.testType(text)
  for char in text:gmatch(".") do os.queueEvent("char", char) end
  os.queueEvent("key", keys.enter, false)
end

function _G.testScreen()
  local lines = {}
  for y = 1, height do lines[y] = (screen.getLine(y)) end
  return table.concat(lines, "\n")
end

-- Simulated peripherals. /test/peripherals lists them as { [name] = { type, width, height } },
-- so they survive a restart. testPlug() attaches or, without a type, removes one.
local fakes, real = {}, {}
for name, value in pairs(peripheral) do real[name] = value end

local function create(name, kind, baseWidth, baseHeight)
  local methods = {}
  if kind == "redstone_relay" then
    local outputs = {}
    function methods.setOutput(side, on)
      if outputs[side] ~= on then
        outputs[side] = on
        local file = fs.open("/test/relay.log", "a")
        file.writeLine(("%d %s %s %s"):format(os.epoch("utc"), name, side, tostring(on)))
        file.close()
      end
    end
    function methods.getOutput(side) return outputs[side] == true end
  elseif kind == "monitor" then
    -- The size is the one at text scale 1.
    local scale = 1
    methods = window.create(term.native(), 1, 1, baseWidth, baseHeight, false)
    function methods.getTextScale() return scale end
    function methods.setTextScale(new)
      if new == scale then return end
      scale = new
      methods.reposition(1, 1, math.max(1, math.floor(baseWidth / new)), math.max(1, math.floor(baseHeight / new)))
      os.queueEvent("monitor_resize", name)
    end
  end
  if kind == "me_bridge" then
    -- /test/stock holds { offline, items = { [id] = { name, count, ... } } }, one count per variant.
    local function stock()
      local file = fs.open("/test/stock", "r")
      local saved = file and textutils.unserialize(file.readAll()) or { items = {} }
      if file then file.close() end
      return saved
    end
    function methods.isOnline() sleep(0.05) return not stock().offline end
    function methods.getItems(filter)
      sleep(0.05) -- the real one answers in the next tick
      local found = {}
      if filter.name and not stock().items[filter.name] then
        if filter.name:find("^minecraft:") then return found end
        return nil, "ITEM_NOT_FOUND"
      end
      for id, item in pairs(stock().items) do
        if not filter.name or filter.name == id then
          for index = 2, #item do
            found[#found + 1] = { name = id, displayName = "[" .. item[1] .. "]", count = item[index], tags = {} }
          end
        end
      end
      return found
    end
  elseif kind == "inventory" then
    function methods.list()
      local file = fs.open("/test/chest", "r")
      local count = file and tonumber(file.readAll()) or 0
      if file then file.close() end
      return { [3] = { name = "minecraft:bone", count = count } }
    end
  end
  fakes[name] = { kind = kind, methods = methods }
end

function _G.testPlug(name, kind, ...)
  local saved = {}
  if fs.exists("/test/peripherals") then
    local file = fs.open("/test/peripherals", "r")
    saved = textutils.unserialize(file.readAll())
    file.close()
  end
  saved[name] = kind and { kind, ... } or nil
  local file = fs.open("/test/peripherals", "w")
  file.write(textutils.serialize(saved))
  file.close()
  if kind then create(name, kind, ...) else fakes[name] = nil end
  os.queueEvent(kind and "peripheral" or "peripheral_detach", name)
end

function _G.testMonitor(name)
  local monitor, lines = fakes[name].methods, {}
  local _, rows = monitor.getSize()
  for y = 1, rows do lines[y] = (monitor.getLine(y)) end
  return ("%g\n"):format(monitor.getTextScale()) .. table.concat(lines, "\n")
end

if fs.exists("/test/peripherals") then
  local file = fs.open("/test/peripherals", "r")
  for name, entry in pairs(textutils.unserialize(file.readAll())) do create(name, table.unpack(entry)) end
  file.close()
end

function peripheral.getNames()
  local names = real.getNames()
  for name in pairs(fakes) do names[#names + 1] = name end
  return names
end
function peripheral.isPresent(name) return fakes[name] ~= nil or real.isPresent(name) end
function peripheral.hasType(name, kind)
  if fakes[name] then return fakes[name].kind == kind end
  return real.hasType(name, kind)
end
function peripheral.call(name, method, ...)
  if fakes[name] then return fakes[name].methods[method](...) end
  return real.call(name, method, ...)
end
function peripheral.wrap(name) return fakes[name] and fakes[name].methods or real.wrap(name) end

local function poll()
  while true do
    if fs.exists("/test/in.lua") then
      local file = fs.open("/test/in.lua", "r")
      local source = file.readAll()
      file.close()
      fs.delete("/test/in.lua")
      local env = setmetatable({ shell = shell }, { __index = _G })
      local chunk, err = load(source, "=test", nil, env)
      local ok, result = false, err
      if chunk then ok, result = pcall(chunk) end
      file = fs.open("/test/out.tmp", "w")
      file.write((ok and "ok:" or "error:") .. tostring(result))
      file.close()
      if fs.exists("/test/out") then fs.delete("/test/out") end
      fs.move("/test/out.tmp", "/test/out")
      if _G.testReboot then os.reboot() end
    end
    -- Not sleep(): a test may send a terminate event, which must not stop this agent.
    local timer = os.startTimer(0.1)
    repeat local event, a = os.pullEventRaw() until event == "timer" and a == timer
  end
end

local file = fs.open("/test/booted", "a")
file.writeLine(tostring(os.epoch("utc")))
file.close()

parallel.waitForAny(poll, function()
  term.redirect(screen)
  if fs.exists("/startup.lua") then
    shell.run("/startup.lua")
  elseif fs.exists("/test/install") then
    local command = fs.open("/test/install", "r")
    local line = command.readAll()
    command.close()
    shell.run(line)
  end
  while true do os.pullEventRaw() end
end)
