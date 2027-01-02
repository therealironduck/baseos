-- Shows and changes one device from elsewhere. The device keeps the only real copy of its
-- settings, so this asks for its description and sends wishes, which it may refuse.
local M = {}
M.__index = M

local ASK_MS = 3000      -- how often to ask, which also keeps the device telling about changes
local SILENT_MS = 7000   -- without an answer for this long, the device is not reachable
local ANSWER_MS = 4000   -- how long a change may take

-- send(id, message) has to sign the message for that device.
function M.new(options)
  return setmetatable({ now = options.now, send = options.send, count = 0 }, M)
end

function M:open(id)
  self.id, self.description, self.rights, self.pending, self.notice = id, nil, nil, nil, nil
  self.opened, self.heard = self.now(), nil
  self:ask()
end

function M:close() self.id, self.description, self.pending, self.notice = nil, nil, nil, nil end

function M:ask()
  self.asked = self.now()
  self.send(self.id, { t = "watch" })
end

function M:tick()
  if not self.id then return end
  local now = self.now()
  if now - self.asked >= ASK_MS then self:ask() end
  if self.pending and now - self.pending.at > ANSWER_MS then
    self.pending, self.notice = nil, "No answer. Check whether the change arrived"
  end
end

-- "loading", "ready" or "silent"
function M:state()
  local now = self.now()
  if self.heard and now - self.heard <= SILENT_MS then return "ready" end
  return not self.heard and now - self.opened <= ANSWER_MS and "loading" or "silent"
end

-- Several screens may control the same device. Everybody hears its answers, so each change
-- needs an ID that no other screen uses.
function M:newId()
  self.count = self.count + 1
  return os.getComputerID() .. "-" .. self.count
end

function M:set(key, value)
  -- Never kept for later: a device that is gone must not change when it returns.
  if self:state() ~= "ready" then return "Not reachable, nothing was changed" end
  self.notice, self.pending = nil, { id = self:newId(), at = self.now() }
  self.send(self.id, { t = "set", body = { id = self.pending.id, key = key, value = value } })
end

-- The server refuses a change with an answer alone, without a description.
function M:receive(id, body)
  if id ~= self.id then return end
  if type(body.panel) == "table" then
    self.description, self.heard = body.panel, self.now()
    self.rights = type(body.rights) == "table" and body.rights or nil
  end
  local answer = body.answer
  if type(answer) == "table" and self.pending and answer.id == self.pending.id then
    self.pending, self.notice = nil, answer.problem and tostring(answer.problem) or nil
  end
end

return M
