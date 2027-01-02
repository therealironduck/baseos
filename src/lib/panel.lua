-- Shows a device's description and lets people change its settings. The device itself and
-- the server draw the same description with it, in any size. It looks like this:
--   status   { text, color, reason }, missing for devices without one
--   enabled  whether it is switched on, missing for devices that cannot be switched
--   info     list of { label, text, color }
--   fields   list of settings, see lib/fields.lua, each with its `value`
-- Colors are names from ui.color.
local strings = require("cc.strings")
local fields = require("lib.fields")
local ui = require("lib.ui")
local M = {}
M.__index = M

-- set(id, value) changes a setting. It may return a problem to show.
function M.new(set)
  return setmetatable({ change = set, view = {}, areas = {} }, M)
end

local function line(left, right, leftColor, rightColor, action)
  return {
    action = action,
    draw = function(x, y, width)
      -- Both sides stay readable: a long value may take what the label does not need.
      local room = math.max(width - 3 - #left, math.floor(width / 2) - 1)
      right = (right or ""):sub(1, room)
      ui.text(x + 1, y, left, leftColor or ui.color.dim, nil, math.max(0, width - 3 - #right))
      ui.text(x + width - 1 - #right, y, right, rightColor)
    end,
  }
end

local function paragraph(rows, text, color, width)
  for _, part in ipairs(strings.wrap(text, math.max(1, width - 4))) do rows[#rows + 1] = line(part, nil, color) end
end

-- The row of a setting in the overview.
local function setting(self, field)
  if field.disabled then return line(field.label, field.disabled, ui.color.dim, ui.color.dim) end
  if field.kind == "heading" then
    return line(field.label, fields.show(field), field.title and ui.color.accent or ui.color.text, ui.color.dim)
  end
  local button = field.kind == "action" or field.kind == "search"
  return line(field.label, button and ">" or fields.show(field), ui.color.text, ui.color.accent, function() self:edit(field) end)
end

local BLANK = { draw = function() end }

function M:set(id, value)
  self.notice = nil
  local problem = self.change(id, value)
  if problem then self.notice = { text = problem, color = "bad" } end
end

function M:edit(field)
  self.notice = nil
  if field.kind == "switch" then return self:set(field.id, not field.value) end
  if field.kind == "action" then return self:set(field.id, true) end
  self.editing = { field = field, text = field.kind == "search" and "" or fields.show({ value = field.value }), view = {} }
end

function M:close() self.editing, self.cursorX = nil, nil end

-- Asks the device for items. They arrive as part of its description.
function M:search(field, text)
  self.editing.problem, self.editing.asked = nil, nil
  local value, problem = fields.check(field, { search = text })
  if value then
    self.editing.asked = value.search
    problem = self.change(field.id, value)
  end
  self.editing.problem = problem
end

function M:save()
  local field = self.editing.field
  if field.kind == "search" and not fields.isItem(self.editing.text) then return self:search(field, self.editing.text) end
  local value, problem = fields.check(field, self.editing.text)
  if value == nil then self.editing.problem = field.label .. " " .. problem return end
  self:close()
  self:set(field.id, value)
end

function M:overview(description, width)
  local rows = {}
  if self.notice then paragraph(rows, self.notice.text, ui.color[self.notice.color], width) end
  local status = description.status
  if status and description.enabled == nil then
    rows[#rows + 1] = line(status.text, nil, ui.color[status.color])
  elseif status then
    local text = description.enabled and " TURN OFF " or " TURN ON "
    local function toggle() self:set("enabled", not description.enabled) end
    rows[#rows + 1] = { action = toggle, draw = function(x, y, inner)
      ui.text(x + 1, y, status.text, ui.color[status.color], nil, inner - 2 - #text)
      ui.text(x + inner - 1 - #text, y, text, ui.color.background,
        description.enabled and ui.color.warn or ui.color.good)
    end }
  end
  if status then
    paragraph(rows, status.reason or "", ui.color.dim, width)
    rows[#rows + 1] = BLANK
  end
  for _, entry in ipairs(description.info or {}) do
    rows[#rows + 1] = line(entry[1], entry[2], nil, ui.color[entry[3] or "text"])
  end
  if #(description.fields or {}) > 0 then
    rows[#rows + 1] = BLANK
    rows[#rows + 1] = line("SETTINGS", nil, ui.color.accent)
    for _, field in ipairs(description.fields) do rows[#rows + 1] = setting(self, field) end
  end
  return rows
end

-- What a search found, below the input field.
function M:results(rows, width)
  local editing = self.editing
  local field, query = editing.field, editing.field.query
  local found = query and editing.asked and query.text == editing.asked and query or nil
  local problem = editing.problem or found and found.problem
  rows[#rows + 1] = { draw = function(x, y)
    ui.button(self.areas, x + 1, y, " SEARCH ", function() self:save() end, ui.color.background, ui.color.good)
    ui.button(self.areas, x + 11, y, " CANCEL ", function() self:close() end, ui.color.text)
  end }
  if problem then return paragraph(rows, problem, ui.color.bad, width) end
  if not editing.asked then return paragraph(rows, "Type a part of the name, or a full ID like minecraft:stone", nil, width) end
  if not found or found.searching then return paragraph(rows, "Searching...", nil, width) end
  for _, item in ipairs(found.items or {}) do
    rows[#rows + 1] = line(item.name, fields.amount(item.count), ui.color.text, ui.color.dim,
      function() self:close() self:set(field.id, item.id) end)
  end
  if #(found.items or {}) == 0 then paragraph(rows, "Nothing in AE2 has this name. A full ID works for items that are not in stock", nil, width) end
  if found.more then paragraph(rows, found.more .. " more. Type more of the name", nil, width) end
end

function M:editor(width)
  local editing, rows = self.editing, {}
  local field = editing.field
  if field.kind == "choice" then
    rows[1] = line(field.label, "CANCEL", ui.color.accent, ui.color.warn, function() self:close() end)
    for _, entry in ipairs(field.options) do
      local chosen = entry[1] == field.value
      rows[#rows + 1] = line((chosen and "\7 " or "  ") .. entry[2], nil, chosen and ui.color.good or ui.color.text, nil,
        function() self:close() self:set(field.id, entry[1]) end)
    end
    return rows
  end
  rows[1] = line(field.label, nil, ui.color.accent)
  rows[#rows + 1] = { draw = function(x, y, inner)
    local visible = editing.text:sub(-(inner - 4))
    ui.text(x + 1, y, " " .. visible, ui.color.text, ui.color.panel, inner - 2)
    self.cursorX, self.cursorY = x + 2 + #visible, y
  end }
  if field.kind == "search" then
    self:results(rows, width)
    return rows
  end
  local hint = {}
  if field.unit then hint[#hint + 1] = "in " .. field.unit end
  if field.min then hint[#hint + 1] = "from " .. field.min end
  if field.kind == "number" and field.max then hint[#hint + 1] = "up to " .. field.max end
  paragraph(rows, editing.problem or table.concat(hint, ", "), editing.problem and ui.color.bad, width)
  rows[#rows + 1] = BLANK
  rows[#rows + 1] = { draw = function(x, y)
    ui.button(self.areas, x + 1, y, " SAVE ", function() self:save() end, ui.color.background, ui.color.good)
    ui.button(self.areas, x + 9, y, " CANCEL ", function() self:close() end, ui.color.text)
  end }
  return rows
end

-- Draws on the current terminal. Call showCursor() after everything else is drawn.
function M:draw(description, x, y, width, height)
  self.areas, self.cursorX = {}, nil
  -- Options and search results may have changed in the meantime.
  for _, field in ipairs(self.editing and description.fields or {}) do
    if field.id == self.editing.field.id then self.editing.field = field end
  end
  local rows = self.editing and self:editor(width) or self:overview(description, width)
  ui.list(self.areas, x, y, width, height, rows, self.editing and self.editing.view or self.view)
end

function M:showCursor()
  if not self.cursorX then return term.setCursorBlink(false) end
  term.setCursorPos(self.cursorX, self.cursorY)
  term.setTextColor(ui.color.text)
  term.setCursorBlink(true)
end

-- Whether typed text belongs to this panel.
function M:isTyping() return self.editing ~= nil and self.editing.field.kind ~= "choice" end

-- Returns whether the event was meant for this panel.
function M:event(event, a, b, c)
  if event == "mouse_click" then return ui.click(self.areas, b, c) end
  if event == "mouse_scroll" then
    local view = self.editing and self.editing.view or self.view
    view.scroll = (view.scroll or 0) + a
    return true
  end
  if not self:isTyping() then return false end
  if event == "char" or event == "paste" then self.editing.text = self.editing.text .. a return true end
  if event == "key" and a == keys.backspace then self.editing.text = self.editing.text:sub(1, -2) return true end
  if event == "key" and (a == keys.enter or a == keys.numPadEnter) then self:save() return true end
  return false
end

return M
