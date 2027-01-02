-- Passes commands of pocket computers on to farms, and the farms' answers back. The devices
-- only obey the server, so this is the place that decides who may do what, with the rights
-- from server/access.lua. Everybody with a pocket computer may look.
local M = {}
M.__index = M

local WATCH_MS = 10000 -- like in lib/app.lua: after this long without a request, nobody is looking

-- send(id, message) has to sign the message for that device.
function M.new(options)
  return setmetatable({ now = options.now, send = options.send, devices = options.devices, access = options.access, viewers = {} }, M)
end

function M:check(id)
  local device = self.devices[id]
  if not device or device.program ~= "pocket" then error("only pocket computers may do this", 0) end
end

function M:command(id, body)
  self:check(id)
  local target, message = self.devices[body.to], body.message
  if not target or not target.farm then error("this is not a farm", 0) end
  if type(message) ~= "table" or message.t ~= "watch" and message.t ~= "set" then error("unknown command", 0) end
  local rights = self.access:pocketRights(id, body.to)
  if message.t == "set" and rights then
    local change = type(message.body) == "table" and message.body or {}
    if not rights[change.key == "enabled" and "switch" or "settings"] then
      return self.send(id, { t = "panel", body = {
        from = body.to, answer = { id = change.id, problem = "You may not do this. Ask an admin" },
      } })
    end
  end
  self.viewers[body.to] = self.viewers[body.to] or {}
  self.viewers[body.to][id] = self.now() + WATCH_MS
  self.send(body.to, { t = message.t, body = message.body })
end

-- A device described itself. Everybody who looks at it gets a copy.
function M:receive(id, body)
  for viewer, untilTime in pairs(self.viewers[id] or {}) do
    if self.now() > untilTime then self.viewers[id][viewer] = nil
    else
      self.send(viewer, { t = "panel", body = {
        from = id, panel = body.panel, answer = body.answer, rights = self.access:pocketRights(viewer, id),
      } })
    end
  end
  if self.viewers[id] and not next(self.viewers[id]) then self.viewers[id] = nil end
end

return M
