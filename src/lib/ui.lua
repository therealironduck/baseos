-- Shared look of all BaseOS screens.
local strings = require("cc.strings")
local M = {}

M.color = {
  background = colors.black, panel = colors.gray, text = colors.white, dim = colors.lightGray,
  accent = colors.cyan, good = colors.lime, warn = colors.orange, bad = colors.red,
}

function M.palette()
  if term.isColor() then
    term.setPaletteColor(colors.black, 0x0B1018)
    term.setPaletteColor(colors.gray, 0x1B2636)
    term.setPaletteColor(colors.lightGray, 0x7F90A6)
    term.setPaletteColor(colors.white, 0xE6EDF5)
    term.setPaletteColor(colors.cyan, 0x35C8F0)
    term.setPaletteColor(colors.lime, 0x3DDC97)
    term.setPaletteColor(colors.orange, 0xFFB454)
    term.setPaletteColor(colors.red, 0xFF5C6C)
  end
end

function M.setup()
  M.palette()
  term.setBackgroundColor(M.color.background)
  term.clear()
end

-- Writes text at a position, cut to `width` and padded so old text disappears.
function M.text(x, y, text, color, background, width)
  text = tostring(text)
  if width then text = text:sub(1, width) .. (" "):rep(width - #text) end
  term.setCursorPos(x, y)
  term.setTextColor(color or M.color.text)
  term.setBackgroundColor(background or M.color.background)
  term.write(text)
end

-- Writes wrapped text and returns how many lines it took.
function M.paragraph(x, y, text, color, width, maxLines)
  local lines = strings.wrap(text, math.max(1, width))
  local count = math.min(#lines, maxLines or #lines)
  for index = 1, count do M.text(x, y + index - 1, lines[index], color, nil, width) end
  return count
end

function M.header(title, right, rightColor)
  local width = term.getSize()
  M.text(1, 1, " " .. title, M.color.accent, M.color.panel, width)
  if right then
    right = right:sub(1, math.max(0, width - #title - 4))
    M.text(width - #right, 1, right, rightColor or M.color.dim, M.color.panel)
  end
end

-- Clickable areas belong to one screen and are collected anew whenever it is drawn.
function M.area(areas, x, y, width, height, action)
  areas[#areas + 1] = { x = x, y = y, width = width, height = height, action = action }
end

function M.button(areas, x, y, text, action, color, background)
  M.text(x, y, text, color or M.color.accent, background or M.color.panel)
  M.area(areas, x, y, #text, 1, action)
end

-- Runs what was drawn last at this position. Returns whether there was something.
function M.click(areas, x, y)
  for index = #areas, 1, -1 do
    local area = areas[index]
    if x >= area.x and x < area.x + area.width and y >= area.y and y < area.y + area.height then
      area.action()
      return true
    end
  end
  return false
end

-- Draws the visible part of a list. A row has draw(x, y, width) and maybe an `action`.
-- `view.scroll` is the number of rows above the visible part. If not everything fits,
-- the last column shows arrows, so touch screens without a mouse wheel work as well.
function M.list(areas, x, y, width, height, rows, view)
  local hidden = math.max(0, #rows - height)
  view.scroll = math.max(0, math.min(view.scroll or 0, hidden))
  local inner = hidden > 0 and width - 2 or width
  for index = 1, height do
    local row, top = rows[view.scroll + index], y + index - 1
    M.text(x, top, "", nil, nil, width)
    if row then
      row.draw(x, top, inner)
      if row.action then M.area(areas, x, top, inner, 1, row.action) end
    end
  end
  local function arrow(top, symbol, step)
    M.button(areas, x + width - 1, top, symbol, function() view.scroll = view.scroll + step end)
  end
  if view.scroll > 0 then arrow(y, "\30", 1 - height) end
  if view.scroll < hidden then arrow(y + height - 1, "\31", height - 1) end
end

return M
