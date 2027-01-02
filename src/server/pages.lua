-- The ACCESS screens of the server: players, roles, rooms and the admin password. Every page
-- is a description like the one of a device, so lib/panel.lua draws it. Every
-- field has a set(value), which saves the change at once and may return a problem.
local Access = require("server.access")
local Panel = require("lib.panel")
local ui = require("lib.ui")
local M = {}
M.__index = M

local HOUR = 3600 * 1000
local PERIODS = {
  { 0, "never" }, { HOUR, "in 1 hour" }, { 6 * HOUR, "in 6 hours" }, { 24 * HOUR, "in 1 day" },
  { 7 * 24 * HOUR, "in 1 week" }, { 30 * 24 * HOUR, "in 30 days" },
}

-- `options`: access, now and devices, the server's list of devices.
function M.new(options)
  return setmetatable({ access = options.access, devices = options.devices, now = options.now, stack = {}, areas = {} }, M)
end

-- Navigation ----------------------------------------------------------------

function M:go(page, ...)
  local arguments = { ... }
  local entry = { build = function() return page(self, table.unpack(arguments)) end }
  entry.panel = Panel.new(function(id, value)
    for _, field in ipairs(entry.fields) do if field.id == id then return field.set(value) end end
  end)
  self.stack[#self.stack + 1] = entry
end

function M:open() self.stack = {} self:go(self.home) end
function M:back() self.stack[#self.stack] = nil end
function M:close() self.stack = {} end
function M:isOpen() return #self.stack > 0 end

-- Fields --------------------------------------------------------------------

local function group(list, label) list[#list + 1] = { id = "title_" .. label, kind = "heading", title = true, label = label } end
local function text(list, label, value) list[#list + 1] = { id = "text_" .. #list, kind = "heading", label = label, value = value } end

local function link(list, label, value, action)
  list[#list + 1] = { id = "link_" .. #list, kind = "action", label = label, symbol = (value and value .. " " or "") .. ">", set = action }
end

-- The question whether it is meant seriously is the list of options.
local function remove(self, list, label, action)
  group(list, "REMOVE")
  list[#list + 1] = { id = "remove", kind = "choice", label = label, value = false, symbol = "-",
    options = { { false, "No, keep it" }, { true, "Yes, remove it" } },
    set = function(value)
      if not value then return end
      local problem = action()
      if not problem then self:back() end
      return problem
    end }
end

local function named(list, none)
  local options = { { "", none } }
  for _, item in ipairs(list) do options[#options + 1] = { item[1], item[2].name } end
  return options
end

function M:deviceName(id)
  local device = self.devices[id]
  return device and device.label or "Computer"
end

-- Which player a pocket computer belongs to.
function M:ownerField(id, label)
  local access = self.access
  return { id = "access_owner_" .. id, kind = "choice", label = label, value = access.data.owners[id] or "",
    options = named(access:sorted("players"), "nobody"),
    set = function(value) access:give(id, value ~= "" and value or nil) end }
end

-- Settings of a device that only the server knows.
function M:deviceFields(id)
  local access, list, device = self.access, {}, self.devices[id]
  if not device or access:adminCount() == 0 then return list end
  group(list, "ACCESS")
  if device.program == "pocket" then
    list[2] = self:ownerField(id, "Player")
  else
    local rooms = access:sorted("rooms")
    list[2] = { id = "access_room", kind = "choice", label = "Room", value = access.data.places[id] or "",
      options = named(rooms, "none"), disabled = #rooms == 0 and "no rooms yet" or nil,
      set = function(value) access:place(id, value ~= "" and value or nil) end }
  end
  return list
end

-- Pages ---------------------------------------------------------------------
-- Each returns a title, its fields and maybe a status.

function M:addField(kind, label, page)
  return { id = "add_" .. kind, kind = "text", label = label, symbol = "+", value = "", set = function(name)
    local problem, id = self.access:add(kind, name)
    if problem then return problem end
    self:go(page, id)
  end }
end

local function password(access, label)
  return { id = "password", kind = "secret", label = label, set = function(value) access:setPassword(value) end }
end

function M:home()
  local access, list = self.access, {}
  if access.damaged then
    return "ACCESS", list, { text = "DAMAGED", color = "bad", reason = "data/access.tbl cannot be read. The README says what to do" }
  end
  if not access:hasPassword() then
    list[1] = password(access, "Admin password")
    list[1].symbol = ">"
    return "ACCESS", list, { text = "NOTHING IS LOCKED", color = "warn",
      reason = "Everybody can use this screen, and every pocket computer can control all farms. Start with a password for this screen" }
  end
  if access:adminCount() == 0 then
    list[1] = { id = "first", kind = "text", label = "Your Minecraft name", symbol = ">", value = "", set = function(name)
      local problem, id = access:add("players", name)
      if not problem then access:setAdmin(id, true) end
      return problem
    end }
    return "ACCESS", list, { text = "ONE MORE STEP", color = "accent",
      reason = "This screen has a password now. Add yourself as the first admin. Pocket computers then need a player to control farms" }
  end

  local pockets = {}
  for id, device in pairs(self.devices) do
    if device.program == "pocket" and not access:owner(id) then pockets[#pockets + 1] = id end
  end
  table.sort(pockets)
  if #pockets > 0 then group(list, "POCKETS WITHOUT A PLAYER") end
  for _, id in ipairs(pockets) do list[#list + 1] = self:ownerField(id, self:deviceName(id) .. " #" .. id) end

  group(list, "PLAYERS")
  for _, item in ipairs(access:sorted("players")) do
    local player, count = item[2], 0
    for _, grant in ipairs(item[2].grants) do if not access:hasEnded(grant) then count = count + 1 end end
    local value = player.admin and "admin" or count == 0 and "no role" or count == 1 and "1 role" or count .. " roles"
    link(list, player.name, value, function() self:go(self.player, item[1]) end)
  end
  list[#list + 1] = self:addField("players", "Add player", self.player)

  group(list, "ROLES")
  for _, item in ipairs(access:sorted("roles")) do
    link(list, item[2].name, nil, function() self:go(self.role, item[1]) end)
  end
  list[#list + 1] = self:addField("roles", "Add role", self.role)

  group(list, "ROOMS")
  for _, item in ipairs(access:sorted("rooms")) do
    link(list, item[2].name, nil, function() self:go(self.room, item[1]) end)
  end
  list[#list + 1] = self:addField("rooms", "Add room", self.room)

  group(list, "THIS SCREEN")
  list[#list + 1] = password(access, "Admin password")
  return "ACCESS", list
end

local function nameField(access, kind, id)
  return { id = "name", kind = "text", label = "Name", value = access.data[kind][id].name,
    set = function(value) return access:rename(kind, id, value) end }
end

function M:player(id)
  local access, list = self.access, {}
  local player = access.data.players[id]
  if not player then return end
  list[1] = nameField(access, "players", id)
  list[2] = { id = "admin", kind = "switch", label = "Admin", value = player.admin == true,
    set = function(value) return access:setAdmin(id, value) end }
  if player.admin then
    text(list, "May do everything, everywhere")
  else
    group(list, "ROLES")
    for _, grant in ipairs(player.grants) do
      local room = access.data.rooms[grant.room]
      local where = access:hasEnded(grant) and "ended" or grant.room == Access.ALL and "all rooms" or room and room.name or "choose a room"
      link(list, access.data.roles[grant.role].name, where, function() self:go(self.grant, id, grant) end)
    end
    local roles = access:sorted("roles")
    list[#list + 1] = { id = "add_grant", kind = "choice", label = "Add role", symbol = "+", options = {},
      disabled = #roles == 0 and "no roles yet" or nil,
      set = function(role)
        -- Without a room it allows nothing yet.
        local grant = { role = role }
        player.grants[#player.grants + 1] = grant
        access:save()
        self:go(self.grant, id, grant)
      end }
    for index, item in ipairs(roles) do list[#list].options[index] = { item[1], item[2].name } end
  end
  group(list, "POCKET COMPUTERS")
  local first = #list
  for pocket, owner in pairs(access.data.owners) do
    if owner == id then text(list, self:deviceName(pocket), "#" .. pocket) end
  end
  if #list == first then text(list, "None. Click a pocket in DEVICES") end
  remove(self, list, "Remove player", function() return access:remove("players", id) end)
  return player.name, list
end

function M:grant(id, grant)
  local access, list = self.access, {}
  local player, position = access.data.players[id], nil
  for index, other in ipairs(player and player.grants or {}) do if other == grant then position = index end end
  if not position then return end

  list[1] = { id = "role", kind = "choice", label = "Role", value = grant.role, options = {},
    set = function(value) grant.role = value access:save() end }
  for index, item in ipairs(access:sorted("roles")) do list[1].options[index] = { item[1], item[2].name } end

  local rooms = { { Access.ALL, "all rooms" } }
  for _, item in ipairs(access:sorted("rooms")) do rooms[#rooms + 1] = { item[1], item[2].name } end
  list[2] = { id = "room", kind = "choice", label = "Room", value = grant.room, options = rooms,
    symbol = not grant.room and "choose a room" or nil,
    set = function(value) grant.room = value access:save() end }

  local periods = { table.unpack(PERIODS) }
  if grant.expires then
    local date = os.date("%Y-%m-%d %H:%M", math.floor(grant.expires / 1000))
    table.insert(periods, 1, { -1, (access:hasEnded(grant) and "ended " or "") .. date })
  end
  list[3] = { id = "ends", kind = "choice", label = "Ends", value = grant.expires and -1 or 0, options = periods,
    set = function(value)
      if value == -1 then return end
      grant.expires = value > 0 and self.now() + value or nil
      access:save()
    end }
  remove(self, list, "Remove role", function() table.remove(player.grants, position) access:save() end)
  return player.name, list
end

function M:role(id)
  local access, list, used = self.access, {}, 0
  local role = access.data.roles[id]
  if not role then return end
  list[1] = nameField(access, "roles", id)
  for _, right in ipairs(Access.RIGHTS) do
    list[#list + 1] = { id = right[1], kind = "switch", label = right[2], value = role[right[1]] == true,
      set = function(value) access:setRight(id, right[1], value) end }
  end
  for _, player in pairs(access.data.players) do
    for _, grant in ipairs(player.grants) do if grant.role == id then used = used + 1 break end end
  end
  text(list, "Players with this role", tostring(used))
  remove(self, list, "Remove role", function() return access:remove("roles", id) end)
  return role.name, list
end

function M:room(id)
  local access, list = self.access, {}
  local room = access.data.rooms[id]
  if not room then return end
  list[1] = nameField(access, "rooms", id)
  group(list, "COMPUTERS")
  for device, place in pairs(access.data.places) do
    if place == id then text(list, self:deviceName(device), "#" .. device) end
  end
  if #list == 2 then text(list, "None. Click a computer in DEVICES") end
  remove(self, list, "Remove room", function() return access:remove("rooms", id) end)
  return room.name, list
end

-- Screen ----------------------------------------------------------------------
-- The same functions as lib/viewer.lua.

function M:draw(height)
  local width, entry = term.getSize(), self.stack[#self.stack]
  local title, fields, status = entry.build()
  -- What it showed was removed, for example by another admin.
  while not title do
    self:back()
    entry = self.stack[#self.stack]
    title, fields, status = entry.build()
  end
  self.areas, entry.fields = {}, fields
  ui.header(title, { back = function() self:back() end, areas = self.areas })
  local top = ui.HEADER + 1
  entry.panel:draw({ fields = fields, status = status }, 1, top, width, height - top + 1)
end

function M:isTyping() return self:isOpen() and self.stack[#self.stack].panel:isTyping() end

function M:showCursor() self.stack[#self.stack].panel:showCursor() end

function M:event(event, a, b, c)
  if event == "mouse_click" and ui.click(self.areas, b, c) then return true end
  return self.stack[#self.stack].panel:event(event, a, b, c)
end

return M
