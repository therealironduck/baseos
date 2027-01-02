-- Hands out the key that the storage computer and the farms share, see lib/group.lua.
local auth = require("lib.auth")
local files = require("lib.files")
local M = {}
M.__index = M

-- `devices` and `keys` are the server's tables, both by device ID.
function M.new(options)
  local self = setmetatable({ path = options.path, devices = options.devices, keys = options.keys, now = options.now }, M)
  local saved = files.loadTable(self.path)
  if saved then self.key = saved.key else self:renew() end
  return self
end

-- Needed when a device leaves, because it still knows the old key. The others get the new
-- one with their next report.
function M:renew()
  self.key = auth.newKey()
  files.saveTable(self.path, { key = self.key })
end

-- The computer that reads the stock. If there are several, always the one with the lowest ID.
function M:provider()
  local found
  for id, device in pairs(self.devices) do
    if device.program == "storage" and self.keys[id] and (not found or id < found) then found = id end
  end
  return found
end

-- What to tell a device that has the key `has`. Nil if it is up to date.
function M:offer(id, has)
  local from = self:provider()
  if not from then return has ~= "" and { none = true } or nil end
  if self.idOf ~= self.key .. from then self.idOf, self.id = self.key .. from, auth.groupId(from, self.key) end
  if has == self.id then return nil end
  -- Never the same nonce twice for one device.
  self.nonce = math.max(self.now(), (self.nonce or 0) + 1)
  return { from = from, nonce = self.nonce, key = auth.wrap(self.keys[id], self.nonce, self.key) }
end

return M
