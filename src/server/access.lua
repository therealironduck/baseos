-- Who may do what: players, roles, rooms and the admin password. No screens and no network
-- in here.
--
-- A player has grants, and each one is a role in one room or in all of them, maybe with an
-- end. Every device belongs to at most one room. Admins may do everything. As long as there
-- is no admin, nothing is restricted.
local auth = require("lib.auth")
local files = require("lib.files")
local M = {}
M.__index = M

M.ALL = "*" -- instead of a room
-- What a role may allow.
M.RIGHTS = {
  { "enter", "Enter rooms" },
  { "switch", "Switch farms" },
  { "settings", "Change settings" },
}

local MAX_NAME = 20
local EVERYTHING = { enter = true, switch = true, settings = true }

local function fresh()
  return {
    players = {}, rooms = {}, count = 3,
    roles = {
      r1 = { name = "Guest", enter = true },
      r2 = { name = "Member", enter = true, switch = true },
      r3 = { name = "Builder", enter = true, switch = true, settings = true },
    },
    places = {}, -- the room of each device
    owners = {}, -- the player of each pocket computer
  }
end

function M.new(options)
  local self = setmetatable({ path = options.path, now = options.now, log = options.log }, M)
  self.data = files.loadTable(self.path)
  if self.data and type(self.data.players) ~= "table" then self.data = nil end
  -- Losing the file by accident must not open everything. Deleting it on purpose does.
  self.damaged = not self.data and fs.exists(self.path)
  self.data = self.data or fresh()
  if self.damaged then self.log("alert", "data/access.tbl is damaged, so nobody has any rights. See the README") end
  return self
end

function M:save(text)
  if self.damaged then error("data/access.tbl is damaged", 0) end
  files.saveTable(self.path, self.data)
  if text then self.log("info", text) end
end

-- Password ------------------------------------------------------------------

function M:hasPassword() return self.damaged or self.data.password ~= nil end

function M:setPassword(text)
  local changed, salt = self.data.password ~= nil, auth.newKey()
  self.data.password = { salt = salt, hash = auth.hashPassword(salt, text) }
  self:save(changed and "The admin password was changed" or "The admin password is set")
end

function M:checkPassword(text)
  local password = self.data.password
  return password ~= nil and auth.hashPassword(password.salt, text) == password.hash
end

-- Rights --------------------------------------------------------------------

function M:adminCount()
  local count = 0
  for _, player in pairs(self.data.players) do if player.admin then count = count + 1 end end
  return count
end

-- Whether anything is restricted at all.
function M:isActive() return self.damaged or self:adminCount() > 0 end

function M:hasEnded(grant) return grant.expires ~= nil and self.now() >= grant.expires end

-- What a player may do with a device, as { enter, switch, settings }.
function M:rights(player, device)
  player = self.data.players[player]
  if self.damaged or not player then return {} end
  if player.admin then return EVERYTHING end
  local rights, place = {}, self.data.places[device]
  for _, grant in ipairs(player.grants) do
    local role = self.data.roles[grant.role]
    if role and grant.room and (grant.room == M.ALL or grant.room == place) and not self:hasEnded(grant) then
      for _, right in ipairs(M.RIGHTS) do rights[right[1]] = rights[right[1]] or role[right[1]] end
    end
  end
  return rights
end

-- The same for whoever holds a pocket computer. Nil if nothing is restricted.
function M:pocketRights(pocket, device)
  if not self:isActive() then return nil end
  return self:rights(self.data.owners[pocket], device)
end

function M:owner(pocket) return self.data.players[self.data.owners[pocket]] end

-- Changes -------------------------------------------------------------------
-- Each returns what is wrong if it is refused.

-- All entries of `kind` ("players", "roles" or "rooms") as { id, entry }, by name.
function M:sorted(kind)
  local list = {}
  for id, entry in pairs(self.data[kind]) do list[#list + 1] = { id, entry } end
  table.sort(list, function(a, b)
    local first, second = a[2].name:lower(), b[2].name:lower()
    if first ~= second then return first < second end
    return a[1] < b[1]
  end)
  return list
end

function M:checkName(kind, name, own)
  if kind == "players" and (not name:find("^[%w_]+$") or #name > 16) then return "This is not a Minecraft name" end
  if #name > MAX_NAME then return "The name must have at most " .. MAX_NAME .. " characters" end
  for id, entry in pairs(self.data[kind]) do
    if id ~= own and entry.name:lower() == name:lower() then return entry.name .. " already exists" end
  end
end

-- Returns the problem, or nil and the new ID.
function M:add(kind, name)
  local problem = self:checkName(kind, name)
  if problem then return problem end
  self.data.count = self.data.count + 1
  local id = kind:sub(1, 1) .. self.data.count
  self.data[kind][id] = { name = name, grants = kind == "players" and {} or nil }
  self:save()
  return nil, id
end

function M:rename(kind, id, name)
  local problem = self:checkName(kind, name, id)
  if problem then return problem end
  self.data[kind][id].name = name
  self:save()
end

function M:setAdmin(id, admin)
  local player = self.data.players[id]
  if not admin and player.admin and self:adminCount() == 1 then return "There has to be at least one admin" end
  player.admin = admin or nil
  self:save(player.name .. (admin and " is an admin now" or " is no admin any more"))
end

function M:setRight(role, right, allowed)
  self.data.roles[role][right] = allowed or nil
  self:save()
end

-- Removes a player, role or room, and everything that refers to it.
function M:remove(kind, id)
  local data, entry = self.data, self.data[kind][id]
  if entry.admin and self:adminCount() == 1 then return "There has to be at least one admin" end
  data[kind][id] = nil
  for _, references in ipairs({ data.places, data.owners }) do
    for device, target in pairs(references) do if target == id then references[device] = nil end end
  end
  for _, player in pairs(data.players) do
    for index = #player.grants, 1, -1 do
      local grant = player.grants[index]
      if grant.role == id or grant.room == id then table.remove(player.grants, index) end
    end
  end
  self:save(entry.name .. " was removed")
end

-- The room of a device or the player of a pocket computer, nil for none.
function M:place(device, room) self.data.places[device] = room self:save() end
function M:give(pocket, player) self.data.owners[pocket] = player self:save() end

-- The device itself is gone.
function M:forget(device)
  if not (self.data.places[device] or self.data.owners[device]) then return end
  self.data.places[device], self.data.owners[device] = nil, nil
  self:save()
end

return M
