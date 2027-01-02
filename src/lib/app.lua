-- Base of every device program: stores its settings, shows them on its own screen and
-- lets the server show and change them too. A program only adds what is special about it:
--   fields   its settings, see lib/fields.lua, with a `default`. `options` may be a
--            function, and `visible(app)` can hide a setting. get() and set(value) replace
--            the normal storage. An entry with list(app) returns several settings, which
--            may change at any time.
--   status   returns { text, color, reason }, plus `alert` if the server should raise one
--            and `rate` for a monitor. Programs with a status can be switched on and off,
--   always   unless this is set
--   screen   replaces the normal screen of the device
--   stock    whether the device needs the key for the stock, see lib/group.lua
--   info     more lines to show, a list of { label, text, color }
local fields = require("lib.fields")
local files = require("lib.files")
local link = require("lib.link")
local monitors = require("lib.monitors")
local net = require("lib.net")
local Panel = require("lib.panel")
local ui = require("lib.ui")
local M = {}
M.__index = M

local WATCH_MS = 10000 -- how long the server hears about every change after it asked

-- Settings that every device has. They are part of device.tbl, which the installer writes.
local NAME = { id = "name", kind = "text", label = "Name" }
local UPDATES = { id = "updates", kind = "choice", label = "Updates",
  options = { { "auto", "automatic" }, { "manual", "ask first" } } }
local MONITOR = { id = "monitor", kind = "choice", label = "Monitor", default = monitors.AUTO, options = monitors.options }
local ENABLED = { id = "enabled", kind = "switch", label = "Switched on", default = false }

function M.new(ctx, device, program)
  program = program or {}
  local self = setmetatable({
    ctx = ctx, device = device, program = program, link = {}, watchedUntil = 0,
    path = fs.combine(ctx.base, "data", "settings.tbl"),
    label = device.label or ("Computer " .. os.getComputerID()),
  }, M)
  self.switchable = program.status ~= nil and not program.always
  self.link.stock = program.stock
  self.values = files.loadTable(self.path) or {}
  self.fields = { NAME }
  for _, field in ipairs(program.fields or {}) do self.fields[#self.fields + 1] = field end
  if program.status then self.fields[#self.fields + 1] = MONITOR end
  self.fields[#self.fields + 1] = UPDATES
  self.panel = Panel.new(function(id, value) return self:set(id, value) end)
  function self.link.summary() return self:summary() end
  return self
end

-- All settings there are at the moment.
function M:allFields()
  local all = {}
  for _, field in ipairs(self.fields) do
    for _, part in ipairs(field.list and field.list(self) or { field }) do all[#all + 1] = part end
  end
  return all
end

function M:get(id)
  if id == "name" then return self.label end
  if id == "updates" then return self.device.updates == "manual" and "manual" or "auto" end
  local value = self.values[id]
  if value ~= nil then return value end
  if id == "enabled" then return ENABLED.default end
  for _, field in ipairs(self.fields) do if field.id == id then return field.default end end
end

-- A setting as data, with everything a screen needs to show and check it.
function M:describeField(field)
  local options = field.options
  if type(options) == "function" then options = options() end
  local value
  if field.get then value = field.get() else value = self:get(field.id) end
  if value == nil then value = field.default end
  return {
    id = field.id, kind = field.kind, label = field.label,
    value = value,
    options = options, min = field.min, max = field.max, unit = field.unit, whole = field.whole,
    title = field.title, disabled = field.disabled, query = field.query,
  }
end

function M:store(id, value)
  if id == "name" or id == "updates" then
    local device = {}
    for key, old in pairs(self.device) do device[key] = old end
    if id == "name" then device.label = value else device.updates = value == "manual" and "manual" or nil end
    files.saveTable(fs.combine(self.ctx.base, "device.tbl"), device)
    self.device.label, self.device.updates = device.label, device.updates
    if id == "name" then
      self.label = value
      os.setComputerLabel(value)
    end
    return
  end
  local values = {}
  for key, old in pairs(self.values) do values[key] = old end
  values[id] = value
  files.saveTable(self.path, values)
  self.values = values
end

-- The only way to change a setting. Returns what is wrong if it was refused.
function M:set(id, value)
  local field = id == "enabled" and self.switchable and ENABLED
  for _, candidate in ipairs(self:allFields()) do if candidate.id == id then field = candidate end end
  if not field then return "This setting does not exist" end
  if field.disabled then return field.label .. " " .. field.disabled end
  local checked, problem = fields.check(self:describeField(field), value)
  if checked == nil then return field.label .. " " .. problem end
  local ok, err
  if field.set then ok, err = pcall(field.set, checked) else ok, err = pcall(self.store, self, id, checked) end
  if not ok then return "Could not be saved: " .. tostring(err) end
  if field.set and err then return err end
  if self.program.changed then self.program.changed(id) end
  os.queueEvent("baseos_status")
end

-- What the server needs for its lists. Sent with every report.
function M:summary()
  local status = self.program.status and self.program.status()
  local enabled
  if self.switchable then enabled = self:get("enabled") end
  return {
    farm = self.switchable, enabled = enabled,
    text = status and status.text, color = status and status.color, reason = status and status.reason,
    alert = status and status.alert,
  }
end

-- Everything there is to see and change, see lib/panel.lua.
function M:describe()
  local description = { name = self.label, fields = {}, info = {} }
  local status = self.program.status and self.program.status()
  if status then
    description.status = { text = status.text, color = status.color, reason = status.reason }
    if self.switchable then description.enabled = self:get("enabled") end
  end
  for _, entry in ipairs(self.program.info and self.program.info() or {}) do
    description.info[#description.info + 1] = entry
  end
  local version = self.ctx.version:sub(1, 7) .. (self.ctx.trial and " (testing)" or "")
  description.info[#description.info + 1] = { "Program", self.device.program }
  description.info[#description.info + 1] = { "Version", version }
  description.info[#description.info + 1] = { "Server", self.device.server and self.device.server.name or "?" }
  description.info[#description.info + 1] = { "ID", "#" .. os.getComputerID() }
  for _, field in ipairs(self:allFields()) do
    if not field.visible or field.visible(self) then
      description.fields[#description.fields + 1] = self:describeField(field)
    end
  end
  return description
end

-- Remote control ----------------------------------------------------------

function M:send(answer)
  local description = self:describe()
  self.sent = textutils.serialize(description, { compact = true, allow_repetitions = true })
  net.toServer({ t = "panel", body = { panel = description, answer = answer } })
end

local function listen(self)
  local own = net.channel(os.getComputerID())
  while true do
    local _, _, channel, _, raw = os.pullEvent("modem_message")
    if channel == own then
      local message, trust = net.fromServer(raw)
      if message and trust == "signed" and (message.t == "watch" or message.t == "set") then
        self.watchedUntil = os.epoch("utc") + WATCH_MS
        local body, answer = message.body, nil
        if message.t == "set" and type(body) == "table" then
          answer = { id = body.id, problem = self:set(body.key, body.value) }
        end
        self:send(answer)
      end
    end
  end
end

-- Screens -----------------------------------------------------------------

function M:notes()
  local status, ctx = self.link, self.ctx
  if status.code then
    return { { "Type on the server:", "warn" }, { ("pair %d %s"):format(os.getComputerID(), status.code), "accent" } }
  end
  if status.activity then return { { status.activity, "accent" } } end
  if ctx.failed then return { { "Update " .. ctx.failed.version:sub(1, 7) .. " failed", "bad" } } end
  if not status.connected then
    return { { status.problem and "Server: " .. status.problem or "Connecting to the server...", "warn" } }
  end
  return {}
end

function M:draw()
  local width, height = term.getSize()
  local connected = self.link.connected
  ui.header(self.label, connected and "ONLINE" or "OFFLINE", connected and ui.color.good or ui.color.warn)
  ui.text(1, 2, "", nil, nil, width)
  local y = 3
  for _, note in ipairs(self:notes()) do
    ui.text(1, y, " " .. note[1], ui.color[note[2]], nil, width)
    y = y + 1
  end
  if y > 3 then ui.text(1, y, "", nil, nil, width) y = y + 1 end
  self.panel:draw(self:describe(), 1, y, width, height - y + 1)
  self.panel:showCursor()
end

-- Tells everybody who shows this device when something about it changed.
function M:publish()
  -- Only what matters at once. Amounts in the reason change all the time and can wait for
  -- the next normal report.
  local state = self:summary()
  local summary = textutils.serialize({ tostring(state.enabled), state.text, state.alert or "", self.label }, { compact = true })
  if summary ~= self.reported then
    self.reported = summary
    self.link.changed = true
    os.queueEvent("baseos_report")
  end
  if os.epoch("utc") < self.watchedUntil then
    local now = textutils.serialize(self:describe(), { compact = true, allow_repetitions = true })
    if now ~= self.sent then self:send() end
  end
  if self.program.status then monitors.show(self:get("monitor"), self.label, self.program.status()) end
end

local function screen(self)
  ui.setup()
  local redraw = { baseos_status = true, term_resize = true, monitor_resize = true, peripheral = true, peripheral_detach = true }
  while true do
    self:draw()
    self:publish()
    repeat
      local event, a, b, c = os.pullEvent()
    until redraw[event] or self.panel:event(event, a, b, c)
  end
end

-- The functions to run with parallel.waitForAny.
function M:tasks()
  return function() link.run(self.ctx, self.device, self.link) end,
    function() listen(self) end,
    self.program.screen or function() screen(self) end
end

return M
