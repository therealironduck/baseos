-- Shows a device's description and lets people change its settings. The device itself and
-- the server draw the same description with it, in any size. It looks like this:
--   status   { text, color, reason }, missing for devices that cannot be switched
--   enabled  whether it is switched on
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

local BLANK = { draw = function() end }

function M:set(id, value)
  self.notice = nil
  local problem = self.change(id, value)
  if problem then self.notice = { text = problem, color = "bad" } end
end

function M:edit(field)
  self.notice = nil
  if field.kind == "switch" then return self:set(field.id, not field.value) end
  self.editing = { field = field, text = tostring(field.value), view = {} }
end

function M:close() self.editing, self.cursorX = nil, nil end

function M:save()
  local field = self.editing.field
  local value, problem = fields.check(field, self.editing.text)
  if value == nil then self.editing.problem = field.label .. " " .. problem return end
  self:close()
  self:set(field.id, value)
end

function M:overview(description, width)
  local rows = {}
  if self.notice then paragraph(rows, self.notice.text, ui.color[self.notice.color], width) end
  local status = description.status
  if status then
    local text = description.enabled and " TURN OFF " or " TURN ON "
    local function toggle() self:set("enabled", not description.enabled) end
    rows[#rows + 1] = { action = toggle, draw = function(x, y, inner)
      ui.text(x + 1, y, status.text, ui.color[status.color], nil, inner - 2 - #text)
      ui.text(x + inner - 1 - #text, y, text, ui.color.background,
        description.enabled and ui.color.warn or ui.color.good)
    end }
    paragraph(rows, status.reason or "", ui.color.dim, width)
    rows[#rows + 1] = BLANK
  end
  for _, entry in ipairs(description.info or {}) do
    rows[#rows + 1] = line(entry[1], entry[2], nil, ui.color[entry[3] or "text"])
  end
  if #(description.fields or {}) > 0 then
    rows[#rows + 1] = BLANK
    rows[#rows + 1] = line("SETTINGS", nil, ui.color.accent)
    for _, field in ipairs(description.fields) do
      rows[#rows + 1] = line(field.label, fields.show(field), ui.color.text, ui.color.accent,
        function() self:edit(field) end)
    end
  end
  return rows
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
