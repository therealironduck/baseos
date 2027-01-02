-- Shows a device's description and lets people change its settings. The device itself and
-- the server draw the same description with it, in any size. It looks like this:
--   status   { text, color, reason }, missing for devices without one
--   enabled  whether it is switched on, missing for devices that cannot be switched
--   info     list of { label, text, color }
--   fields   list of settings, see lib/fields.lua, each with its `value`
--   about    like info, for what rarely matters
--   rights   what may be changed here, as { switch, settings }. Without it, everything
-- Colors are names from ui.color.
local fields = require("lib.fields")
local ui = require("lib.ui")
local M = {}
M.__index = M

-- set(id, value) changes a setting. It may return a problem to show.
function M.new(set)
  return setmetatable({ change = set, view = {}, areas = {} }, M)
end

-- The row of a setting in the overview.
local function setting(self, field)
  if field.disabled then return ui.line(field.label, field.disabled, "dim", "dim") end
  if field.kind == "heading" then return ui.line(field.label, fields.show(field), "text", "dim") end
  if self.readOnly then return ui.line(field.label, fields.show(field), "dim", "text") end
  local function edit() self:edit(field) end
  if field.kind == "switch" then
    return { action = edit, draw = function(x, y, width, background)
      ui.text(x, y, field.label, nil, background, width - 5)
      ui.switch(x + width - 4, y, field.value, background)
    end }
  end
  local symbol = field.symbol or ({ action = ">", search = "+" })[field.kind]
  return ui.line(field.label, symbol or fields.show(field), "text", "accent", edit)
end

function M:set(id, value)
  self.notice = self.change(id, value)
end

function M:edit(field)
  self.notice = nil
  if field.kind == "switch" then return self:set(field.id, not field.value) end
  if field.kind == "action" then return self:set(field.id, true) end
  self.editing = { field = field, text = (field.kind == "search" or field.kind == "secret") and "" or fields.show({ value = field.value }), view = {} }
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

-- What the device does, with its switch.
function M:status(description, width)
  local status, content = description.status, {}
  local on, rights = description.enabled, description.rights
  local may = not rights or rights.switch
  content[1] = { draw = function(x, y, inner, background)
    ui.text(x, y, ui.DOT .. " " .. status.text, ui.color[status.color], background, inner)
    if on == nil or not may then return end
    local text = on and "TURN OFF" or "TURN ON"
    ui.button(self.areas, x + inner - #text - 2, y, text, function() self:set("enabled", not on) end,
      on and "warn" or "good", background)
  end }
  ui.paragraph(content, status.reason or "", "text", width)
  if on ~= nil and not may then ui.paragraph(content, "You may not switch this farm", "dim", width) end
  return content
end

function M:overview(description, width)
  local rows, content = {}, {}
  local status = description.status
  if status then content = self:status(description, width) end
  for _, entry in ipairs(description.info or {}) do content[#content + 1] = ui.line(entry[1], entry[2], nil, entry[3]) end
  if #content > 0 then ui.card(rows, content, status and ui.soft[status.color]) end

  local title, group = "SETTINGS", {}
  self.readOnly = description.rights ~= nil and not description.rights.settings
  if self.readOnly then ui.paragraph(group, "You may not change these", "dim", width) end
  local function finish()
    if #group == 0 then return end
    ui.heading(rows, title)
    ui.card(rows, group)
  end
  for _, field in ipairs(description.fields or {}) do
    if field.kind == "heading" and field.title then
      finish()
      title, group = field.label, {}
    else
      group[#group + 1] = setting(self, field)
    end
  end
  finish()

  if #(description.about or {}) > 0 then
    local about = {}
    for index, entry in ipairs(description.about) do about[index] = ui.line(entry[1], entry[2], nil, entry[3]) end
    ui.heading(rows, "ABOUT")
    ui.card(rows, about)
  end
  return rows
end

-- What a search found, below the input field.
function M:results(rows, width)
  local editing, content = self.editing, {}
  local field, query = editing.field, editing.field.query
  local found = query and editing.asked and query.text == editing.asked and query or nil
  local problem = editing.problem or found and found.problem
  local function say(text) ui.paragraph(content, text, "dim", width) end
  if problem then return ui.notice(rows, { { problem, "bad" } }, width) end
  if not editing.asked then say("Type a part of the name, or a full ID like minecraft:stone")
  elseif not found or found.searching then say("Searching...")
  else
    for _, item in ipairs(found.items or {}) do
      content[#content + 1] = ui.line(item.name, fields.amount(item.count), "text", "dim",
        function() self:close() self:set(field.id, item.id) end)
    end
    if #content == 0 then say("Nothing in AE2 has this name. A full ID works for items that are not in stock") end
    if found.more then say(found.more .. " more. Type more of the name") end
  end
  ui.card(rows, content)
end

local function choices(self, rows)
  local field, content = self.editing.field, {}
  ui.heading(rows, field.label, function(x, y) ui.button(self.areas, x, y, "CANCEL", function() self:close() end) end)
  for _, entry in ipairs(field.options) do
    local chosen = entry[1] == field.value
    content[#content + 1] = ui.line((chosen and ui.DOT .. " " or "  ") .. entry[2], nil, chosen and "good" or "text", nil,
      function() self:close() self:set(field.id, entry[1]) end)
  end
  ui.card(rows, content)
  return rows
end

function M:editor(width)
  local editing, rows, content = self.editing, {}, {}
  local field = editing.field
  if field.kind == "choice" then return choices(self, rows) end
  ui.heading(rows, (field.label:gsub("^%s+", "")))
  local function edge(upper)
    return { draw = function(x, y, inner, background) ui.edge(x, y, inner, upper, ui.color.raised, background) end }
  end
  content[1] = edge(true)
  content[2] = { draw = function(x, y, inner)
    local shown = field.kind == "secret" and ("*"):rep(#editing.text) or editing.text
    local visible = shown:sub(-math.max(1, inner - 3))
    ui.text(x, y, " " .. visible, nil, ui.color.raised, inner)
    self.cursorX, self.cursorY = x + 1 + #visible, y
  end }
  content[3] = edge(false)
  local search, hint = field.kind == "search", {}
  if field.unit then hint[#hint + 1] = "in " .. field.unit end
  if field.min then hint[#hint + 1] = "from " .. field.min end
  if field.kind == "number" and field.max then hint[#hint + 1] = "up to " .. field.max end
  if not search then
    hint = editing.problem or table.concat(hint, ", ")
    if hint ~= "" then ui.paragraph(content, hint, editing.problem and "bad" or "dim", width) end
  end
  local text = search and "SEARCH" or "SAVE"
  content[#content + 1] = { draw = function(x, y, _, background)
    ui.pillTop(x, y + 1, #text, ui.color.good, background)
    ui.pillTop(x + #text + 3, y + 1, 6, ui.color.raised, background)
  end }
  content[#content + 1] = { draw = function(x, y, _, background)
    ui.button(self.areas, x, y, text, function() self:save() end, "good", background)
    ui.button(self.areas, x + #text + 3, y, "CANCEL", function() self:close() end, nil, background)
  end }
  ui.card(rows, content)
  if search then self:results(rows, width) end
  return rows
end

-- Draws on the current terminal, with a `problem` from elsewhere above everything else.
-- Call showCursor() after the rest of the screen is drawn.
function M:draw(description, x, y, width, height, problem)
  self.areas, self.cursorX = {}, nil
  -- Options and search results may have changed in the meantime.
  for _, field in ipairs(self.editing and description.fields or {}) do
    if field.id == self.editing.field.id then self.editing.field = field end
  end
  local notices = {}
  for _, text in ipairs({ self.notice or "", problem or "" }) do
    if text ~= "" then ui.notice(notices, { { text, "bad" } }, width) end
  end
  local top = ui.rows(x, y, width, notices, height - 3)
  y, height = top, height - (top - y)
  local rows = self.editing and self:editor(width) or self:overview(description, width)
  ui.list(self.areas, x, y, width, height, rows, self.editing and self.editing.view or self.view)
end

function M:showCursor()
  if not self.cursorX then return term.setCursorBlink(false) end
  term.setCursorPos(self.cursorX, self.cursorY)
  term.setTextColor(ui.color.accent)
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
