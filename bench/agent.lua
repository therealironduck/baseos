-- Runs before BaseOS on every computer of the test bench. It connects the modem to the
-- other emulators, adds keyboard shortcuts and starts the real /startup.lua.
if not periphemu then return end

local function read(path)
  local file = assert(fs.open(path, "r"))
  local text = file.readAll()
  file.close()
  return text
end
local bench = textutils.unserializeJSON(read("/bench.json"))

-- Modem -------------------------------------------------------------------
-- Emulated modems only reach computers in the same process, so messages also go
-- through the relay in bench.py.

local SIDE = "top"
periphemu.create(SIDE, "modem")
local call = peripheral.call
local socket, retry, waiting = nil, nil, {}

local function flush()
  while socket and waiting[1] do
    if not pcall(socket.send, waiting[1], true) then return end
    table.remove(waiting, 1)
  end
end

function peripheral.call(name, method, ...)
  if name == SIDE and method == "transmit" then
    waiting[#waiting + 1] = textutils.serialize({ ... }, { compact = true, allow_repetitions = true })
    flush()
  end
  return call(name, method, ...)
end

-- Returns true for events that belong to the relay and not to the computer.
local function relay(event, a, b)
  if event == "timer" and a == retry then
    http.websocketAsync(bench.relay)
  elseif a ~= bench.relay then
    return false
  elseif event == "websocket_success" then
    socket = b
    flush()
  elseif event == "websocket_message" then
    local channel, reply, message = table.unpack(textutils.unserialize(b))
    if call(SIDE, "isOpen", channel) then
      os.queueEvent("modem_message", SIDE, channel, reply, message, 1)
    end
  elseif event == "websocket_closed" or event == "websocket_failure" then
    socket, retry = nil, os.startTimer(1)
  end
  return true
end

-- Keyboard ----------------------------------------------------------------
-- In a terminal, Ctrl+<letter> arrives as a key event with the letter's position in
-- the alphabet. Normal letters send a char event first, which tells them apart.

local typed = false
local function shortcut(event, key)
  if event == "char" then typed = true end
  if event ~= "key" then return nil end
  local normal = typed
  typed = false
  if normal then return nil end
  return ({ [20] = "terminate", [18] = "reboot", [17] = "shutdown" })[key]
end

-- Main --------------------------------------------------------------------

local function main()
  while not fs.exists("/startup.lua") do
    shell.run(bench.install)
    -- Only reached if the installation failed. Ctrl+T leads to the shell.
    if not pcall(sleep, 3) then break end
  end
  if fs.exists("/startup.lua") then shell.run("/startup.lua") end
  while true do shell.run("shell") end
end

http.websocketAsync(bench.relay)
local program, filter = coroutine.create(main), nil
local event = { n = 0 }
while true do
  if event.n == 0 or filter == nil or filter == event[1] or event[1] == "terminate" then
    local ok, result = coroutine.resume(program, table.unpack(event, 1, event.n))
    if not ok then error(result, 0) end
    filter = result
  end
  repeat event = table.pack(os.pullEventRaw()) until not relay(table.unpack(event, 1, event.n))
  local action = shortcut(event[1], event[2])
  if action == "reboot" then os.reboot() end
  if action == "shutdown" then os.shutdown() end
  if action == "terminate" then event = { n = 1, "terminate" } end
end
