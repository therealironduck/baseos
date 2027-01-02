-- Messages between BaseOS computers.
--
-- Signed messages carry the receiver (`to`), a time and a signature (`mac`) in addition
-- to the usual fields. Releases from before signing ignore these three, so both kinds
-- can talk to each other.
--
-- The messages used for updates (hello, manifest, file) must stay compatible:
-- old and new releases talk to each other during every rollout. So must `ping`, because
-- the servers of other players may run any release.
local auth = require("lib.auth")
local M = {}

local PROTOCOL = "baseos"
local MAX_AGE = 60 * 1000
M.DISCOVERY = 4209 -- all servers answer a `ping` here, see lib/servers.lua
M.DEFAULT_PORT = 4210
M.GROUP = "group"
M.port = M.DEFAULT_PORT -- the server's channel
local serverId -- the server this device belongs to, once it is known
local counter, lastSent = 0, 0
local started = os.epoch("utc")

-- The other sides this computer shares a key with. The server uses device IDs as names.
-- A device uses "server", and "pending" for a code that is not confirmed yet.
local peers = {}

function M.setKey(name, key)
  -- Messages from before the start may be repetitions of ones handled back then.
  peers[name] = key and { sign = auth.signer(key), last = started } or nil
end

-- The key shared by the storage computer and all farms, see lib/group.lua.
local group
function M.setGroupKey(key) group = key and { sign = auth.signer(key), last = {} } or nil end

function M.hasKey(name) return peers[name] ~= nil end

function M.useServer(id, port) serverId, M.port = id, port end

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

-- Adds the sender and, if there is a key for `peer`, the signature.
function M.seal(message, to, peer)
  message.p, message.from = PROTOCOL, os.getComputerID()
  local sign = peer == M.GROUP and group and group.sign or peers[peer] and peers[peer].sign
  if sign then
    -- Never the same time twice, so the receiver can recognize repeated messages.
    lastSent = math.max(os.epoch("utc"), lastSent + 1)
    message.to, message.time = to, lastSent
    message.mac = sign(message)
  end
  return message
end

local function transmit(channel, message)
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "modem") then
      pcall(peripheral.call, name, "transmit", channel, M.channel(message.from), message)
    end
  end
end

-- `server` tells other servers on the same channel that they are not meant.
function M.toServer(message, channel)
  message.server = serverId
  transmit(channel or M.port, M.seal(message, "server", "server"))
end

function M.toDevice(id, message, unsigned)
  transmit(M.channel(id), M.seal(message, id, not unsigned and id or nil))
end

-- Sends a message to devices that share the group key, without the server. `to` is the ID
-- of a device, or a word that all receivers know.
function M.toGroup(channel, to, message)
  if group then transmit(channel, M.seal(message, to, M.GROUP)) end
end

local function isMessage(message)
  return type(message) == "table" and message.p == PROTOCOL
    and type(message.from) == "number" and type(message.t) == "string"
end

-- Returns "signed", "bad", or nil if the message is repeated or outdated.
local function verify(message, to, peer)
  local ok, mac = pcall(peer.sign, message)
  if not ok or mac ~= message.mac or message.to ~= to or type(message.time) ~= "number" then return "bad" end
  local now = os.epoch("utc")
  if peer.last > now + MAX_AGE then peer.last = 0 end -- the clock was set back
  if message.time <= peer.last or math.abs(now - message.time) > MAX_AGE then return nil end
  peer.last = message.time
  return "signed"
end

-- Returns a message from another device of the group, or nil if it is not genuine.
function M.fromGroup(raw, to)
  if not group or not isMessage(raw) or raw.mac == nil then return nil end
  local peer = { sign = group.sign, last = group.last[raw.from] or started }
  if verify(raw, to, peer) ~= "signed" then return nil end
  group.last[raw.from] = peer.last
  return raw
end

-- Checks a received message. Returns it together with how far it can be trusted:
--   "signed"  it is genuine, new and meant for this computer
--   "none"    it has no signature, or there is no key to check it with
--   "bad"     the signature is wrong
-- Repeated and outdated messages return nil, like everything that is not from BaseOS.
function M.decode(message, to, name)
  if not isMessage(message) then return nil end
  local peer = peers[name]
  if message.mac == nil or not peer then return message, "none" end
  local trust = verify(message, to, peer)
  if trust then return message, trust end
end

-- A valid signature counts more than the ID of the server, here and in fromServer(), so a
-- server can move to another computer together with its keys.
function M.fromDevice(raw)
  local message, trust = M.decode(raw, "server", type(raw) == "table" and raw.from or nil)
  if message and trust ~= "signed" and message.server ~= nil and message.server ~= os.getComputerID() then return nil end
  return message, trust
end

-- Called when the server uses the key of the pending code for the first time.
function M.onPaired() end

local function fromServer(raw)
  local own = os.getComputerID()
  local message, trust = M.decode(raw, own, "server")
  if message and message.mac and trust ~= "signed" and peers.pending then
    message, trust = M.decode(raw, own, "pending")
    if trust == "signed" then
      peers.server, peers.pending = peers.pending, nil
      M.onPaired()
    end
  end
  if trust == "bad" then return nil end
  if trust == "none" and serverId and message.from ~= serverId then return nil end
  if trust == "none" and peers.server then
    -- All an unsigned message may do to a paired device is make it show a code.
    if message.t ~= "reply" or type(message.body) ~= "table" or message.body.paired ~= false then return nil end
    return { t = "reply", id = message.id, body = { paired = false } }, trust
  end
  return message, trust
end

-- Several parts of a program may look at the same message. Only the first one would
-- accept it, because it looks repeated to the others, so they all get the same answer.
local lastRaw, lastMessage, lastTrust
function M.fromServer(raw)
  if type(raw) ~= "table" or raw ~= lastRaw then
    lastRaw, lastMessage, lastTrust = raw, fromServer(raw)
  end
  return lastMessage, lastTrust
end

-- Ask the server something and wait for its answer. Returns the answer, nil and how far
-- it can be trusted, or nil, reason on failure. `channel` is only needed for a `ping`.
function M.request(kind, body, timeout, tries, channel)
  local own = M.channel(os.getComputerID())
  for _ = 1, tries or 1 do
    if M.open(own) == 0 then return nil, "no modem attached" end
    counter = counter + 1
    local id = ("%d-%d-%d"):format(os.getComputerID(), os.epoch("utc"), counter)
    M.toServer({ t = kind, id = id, body = body }, channel)
    local timer = os.startTimer(timeout or 3)
    while true do
      local event, a, receiver, _, raw = os.pullEvent()
      if event == "timer" and a == timer then break end
      if event == "modem_message" and receiver == own then
        local message, trust = M.fromServer(raw)
        if message and message.t == "reply" and message.id == id then
          os.cancelTimer(timer)
          if message.err then return nil, message.err end
          return message.body, nil, trust
        end
      end
    end
  end
  return nil, "server does not answer"
end

return M
