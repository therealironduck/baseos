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
  local options = { { M.AUTO, "attached directly" }, { M.NONE, "none" } }
  for _, name in ipairs(list()) do
    if not isSide(name) then options[#options + 1] = { name, name:gsub("_", " ") .. "" } end
  end
  return options
end

local function wrap(text, width) return text == "" and {} or strings.wrap(text, width) end

-- The largest text that shows everything.
local function fit(monitor, name, status)
  local needed = math.max(#name, #status.text)
  for scale = 5, 0.5, -0.5 do
    monitor.setTextScale(scale)
    local width, height = monitor.getSize()
    local rows = 2 + #wrap(status.reason or "", width - 2) + (status.rate and 1 or 0)
    if width >= math.max(needed, #(status.rate or "")) + 2 and height >= rows then return end
  end
end

local function draw(name, status)
  local width, height = term.getSize()
  term.setBackgroundColor(ui.color.background)
  term.clear()
  ui.text(1, 1, " " .. name, ui.color.accent, ui.color.panel, width)
  ui.text(2, 2, status.text, ui.color[status.color], nil, width - 1)
  local y = 3
  if status.rate then
    ui.text(2, y, status.rate, nil, nil, width - 1)
    y = y + 1
  end
  for index, part in ipairs(wrap(status.reason or "", math.max(1, width - 2))) do
    if y + index - 1 <= height then ui.text(2, y + index - 1, part, ui.color.dim, nil, width - 1) end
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
        fit(monitor, name, status)
        draw(name, status)
        shown[side] = { content = content, size = size() }
      end)
      term.redirect(previous)
      -- It may have been broken while drawing. Then there is nothing left to show.
      if not ok and peripheral.hasType(side, "monitor") then error(err, 0) end
    end
  end
end

return M
