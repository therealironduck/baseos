-- Shows the state of a farm on monitors. Display only, because a monitor does not say
-- who touched it.
local strings = require("cc.strings")
local ui = require("lib.ui")
local M = {}

M.AUTO, M.NONE = "", "none"
local shown = {} -- what each monitor shows and its size, to avoid needless work

local function isSide(name)
  for _, side in ipairs(redstone.getSides()) do if side == name then return true end end
  return false
end

local function list()
  local names = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "monitor") then names[#names + 1] = name end
  end
  table.sort(names)
  return names
end

-- By default only monitors that touch the computer are used. Others may hang on the same
-- cable, but belong to another farm.
function M.options()
  local options = { { M.AUTO, "attached" }, { M.NONE, "none" } }
  for _, name in ipairs(list()) do
    if not isSide(name) then options[#options + 1] = { name, name:gsub("_", " ") .. "" } end
  end
  return options
end

local function wrap(text, width) return text == "" and {} or strings.wrap(text, width) end

-- The lines below the name, each with its color.
local function content(status, width, margin)
  local lines = {}
  if margin > 0 then lines[1] = { "", "dim" } end
  if status.rate then lines[#lines + 1] = { status.rate, "text" } end
  for _, part in ipairs(wrap(status.reason or "", math.max(1, width - 2 * margin))) do lines[#lines + 1] = { part, "dim" } end
  return lines
end

-- The largest text scale that shows everything with this margin, or nil.
local function largest(monitor, name, status, margin)
  local needed = math.max(#name, #status.text + 2, #(status.rate or ""))
  for scale = 5, 0.5, -0.5 do
    monitor.setTextScale(scale)
    local width, height = monitor.getSize()
    local rows = 2 + #content(status, width, margin) + (margin > 0 and 2 or 0)
    if width >= needed + 2 * margin and height >= rows then return scale end
  end
end

-- Chooses the text size and returns the margin. Small monitors have no room for one:
-- text that can be read from far away matters more.
local function fit(monitor, name, status)
  local tight, roomy = largest(monitor, name, status, 0) or 0.5, largest(monitor, name, status, 1)
  local margin = roomy and roomy >= tight * 0.7 and 1 or 0
  monitor.setTextScale(margin == 1 and roomy or tight)
  return margin
end

local function draw(name, status, margin)
  local width, height = term.getSize()
  local soft = ui.soft[status.color] or ui.color.panel
  local function center(y, text, color, background)
    text = text:sub(1, width)
    ui.text(1, y, "", nil, background, width)
    ui.text(math.floor((width - #text) / 2) + 1, y, text, color, background)
  end
  term.setBackgroundColor(soft)
  term.clear()
  local y = 1
  if margin > 0 then ui.gradient(1, width, ui.color.panel) y = 2 end
  center(y, name, ui.color.text, ui.color.panel)
  if margin > 0 then
    y = y + 1
    ui.text(1, y, ("\143"):rep(width), ui.color.panel, soft)
  end
  -- The state and its reason share the rest evenly.
  local lines = content(status, width, margin)
  y = y + 1 + math.max(0, math.floor((height - y - 1 - #lines) / 2))
  local x = math.max(1, math.floor((width - #status.text - 2) / 2) + 1)
  ui.pill(x, y, status.text, ui.color.background, ui.color[status.color], soft)
  if y > 4 then ui.pillTop(x, y, #status.text, ui.color[status.color], soft) end
  for index, line in ipairs(lines) do
    if y + index <= height then center(y + index, line[1], ui.color[line[2]], soft) end
  end
end

function M.show(choice, name, status)
  local wanted = {}
  for _, monitor in ipairs(choice == M.NONE and {} or list()) do
    if monitor == choice or (choice == M.AUTO and isSide(monitor)) then wanted[monitor] = true end
  end
  for monitor in pairs(shown) do
    if not wanted[monitor] then
      shown[monitor] = nil
      if peripheral.hasType(monitor, "monitor") then
        peripheral.call(monitor, "setBackgroundColor", colors.black)
        peripheral.call(monitor, "clear")
      end
    end
  end
  for side in pairs(wanted) do
    local monitor = peripheral.wrap(side)
    -- Changing the text size reports a new size as well, so compare instead of reacting to it.
    local content = table.concat({ name, status.text, status.color, status.reason or "", status.rate or "" }, "\n")
    local function size() return ("%dx%d"):format(monitor.getSize()) end
    if not shown[side] or shown[side].content ~= content or shown[side].size ~= size() then
      local previous = term.redirect(monitor)
      local ok, err = pcall(function()
        ui.palette()
        draw(name, status, fit(monitor, name, status))
        shown[side] = { content = content, size = size() }
      end)
      term.redirect(previous)
      -- It may have been broken while drawing. Then there is nothing left to show.
      if not ok and peripheral.hasType(side, "monitor") then error(err, 0) end
    end
  end
end

return M
