-- Messages between BaseOS computers. All traffic goes through send() and decode(),
-- which is where signing will be added.
--
-- The messages used for updates (hello, manifest, file) must stay compatible:
-- old and new releases talk to each other during every rollout.
local M = {}

local PROTOCOL = "baseos"
M.SERVER = 4210
local counter = 0

function M.channel(id) return 10000 + id % 50000 end

-- Opens the channel on every attached modem and returns how many there are.
function M.open(channel)
  local count = 0
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "modem") then
      count = count + 1
      if not peripheral.call(name, "isOpen", channel) then peripheral.call(name, "open", channel) end
    end
  end
  return count
end

function M.send(channel, message)
  message.p, message.from = PROTOCOL, os.getComputerID()
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "modem") then
      pcall(peripheral.call, name, "transmit", channel, M.channel(message.from), message)
    end
  end
end

function M.decode(message)
  if type(message) ~= "table" or message.p ~= PROTOCOL
    or type(message.from) ~= "number" or type(message.t) ~= "string" then return nil end
  return message
end

-- Ask the server something and wait for its answer. Returns nil, reason on failure.
function M.request(kind, body, timeout, tries)
  local own = M.channel(os.getComputerID())
  for _ = 1, tries or 1 do
    if M.open(own) == 0 then return nil, "no modem attached" end
    counter = counter + 1
    local id = ("%d-%d-%d"):format(os.getComputerID(), os.epoch("utc"), counter)
    M.send(M.SERVER, { t = kind, id = id, body = body })
    local timer = os.startTimer(timeout or 3)
    while true do
      local event, a, channel, _, raw = os.pullEvent()
      if event == "timer" and a == timer then break end
      if event == "modem_message" and channel == own then
        local message = M.decode(raw)
        if message and message.t == "reply" and message.id == id then
          os.cancelTimer(timer)
          if message.err then return nil, message.err end
          return message.body
        end
      end
    end
  end
  return nil, "server does not answer"
end

return M
