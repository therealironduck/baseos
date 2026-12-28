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
