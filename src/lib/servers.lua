-- Finds BaseOS servers. Several players can run their own one on the same Minecraft
-- server: each has a name and listens on its own port, a modem channel. All of them
-- answer a `ping` on a shared channel, so nobody has to know a port.
local net = require("lib.net")
local M = {}

function M.isPort(value)
  return type(value) == "number" and value % 1 == 0 and value >= 1 and value <= 9999 and value ~= net.DISCOVERY
end

-- Checks what a server says about itself. Returns { id, name, port }, or nil if it makes no sense.
function M.check(info)
  if type(info) ~= "table" or type(info.id) ~= "number" or not M.isPort(info.port) then return nil end
  local name = type(info.name) == "string" and info.name:gsub("%c", " "):sub(1, 30) or "?"
  return { id = info.id, name = name, port = info.port }
end

-- Returns a list of all servers that answer, the nearest one first. They also have a
-- `distance`, unless they are in another dimension. Returns nil, reason without a modem.
function M.scan(seconds)
  local own = net.channel(os.getComputerID())
  if net.open(own) == 0 then return nil, "no modem attached" end
  local known, list = {}, {}
  local id = "scan-" .. os.epoch("utc")
  net.toServer({ t = "ping", id = id, body = {} }, net.DISCOVERY)
  local timer = os.startTimer(seconds)
  while true do
    local event, a, channel, _, raw, distance = os.pullEvent()
    if event == "timer" and a == timer then break end
    if event == "modem_message" and channel == own then
      local message = net.fromServer(raw)
      local info = message and message.t == "reply" and message.id == id and M.check(message.body)
      if info and info.id == message.from and not known[info.id] then
        known[info.id], info.distance = true, distance
        list[#list + 1] = info
      end
    end
  end
  table.sort(list, function(a, b)
    local da, db = a.distance or math.huge, b.distance or math.huge
    if da ~= db then return da < db end
    return a.id < b.id
  end)
  return list
end

-- The server that a person means: its name or its ID.
function M.find(list, text)
  for _, info in ipairs(list) do
    if info.name:lower() == text:lower() or tostring(info.id) == text then return info end
  end
end

-- Who already uses a port, if anybody.
function M.userOf(list, port)
  for _, info in ipairs(list) do if info.port == port then return info end end
end

-- The wanted port, or the next one that nobody uses.
function M.freePort(list, port)
  while M.userOf(list, port) or not M.isPort(port) do port = port % 9999 + 1 end
  return port
end

return M
