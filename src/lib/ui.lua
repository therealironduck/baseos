-- Shared look of all BaseOS screens: a dark theme with rounded cards, pills and a header.
--
-- Round corners and thin gaps use the characters 128 to 159. They split a cell into 2x3
-- blocks: +1 top left, +2 top right, +4 middle left, +8 middle right, +16 bottom left. The
-- bottom right block always has the background color, so some shapes swap both colors.
local strings = require("cc.strings")
local M = {}

M.color = {
  background = colors.black, panel = colors.gray, raised = colors.pink,
  text = colors.white, dim = colors.lightGray,
  accent = colors.cyan, good = colors.lime, warn = colors.orange, bad = colors.red,
}

-- Dark versions of the same colors, as the background of a card.
M.soft = {
  accent = colors.blue, good = colors.green, warn = colors.brown, bad = colors.purple,
  text = colors.gray, dim = colors.gray,
}

local GRADIENT = { colors.cyan, colors.lightBlue, colors.magenta }
local PALETTE = {
  [colors.black] = 0x0A0E16, [colors.gray] = 0x171F2E, [colors.pink] = 0x2A364B,
  [colors.lightGray] = 0x8796AD, [colors.white] = 0xEDF2F9,
  [colors.cyan] = 0x3CCBF4, [colors.lightBlue] = 0x5B8CFF, [colors.magenta] = 0x9B6DFF,
  [colors.lime] = 0x3FE0A0, [colors.orange] = 0xFFB85C, [colors.red] = 0xFF6478,
  [colors.blue] = 0x11344A, [colors.green] = 0x10382F, [colors.brown] = 0x3F2E1A, [colors.purple] = 0x431D2B,
}

M.HEADER = 3 -- lines of the header
M.DOT = "\7"

function M.palette()
  if not term.isColor() then return end
  for color, value in pairs(PALETTE) do term.setPaletteColor(color, value) end
end

-- An empty screen with the normal colors, for the shell after BaseOS has stopped.
function M.leave()
  for color in pairs(PALETTE) do term.setPaletteColor(color, term.nativePaletteColor(color)) end
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
  term.clear()
  term.setCursorPos(1, 1)
end

function M.setup()
  M.palette()
  term.setBackgroundColor(M.color.background)
  term.clear()
end

-- Writes text at a position, cut to `width` and padded so old text disappears.
function M.text(x, y, text, color, background, width)
  text = tostring(text)
  if width then text = text:sub(1, math.max(0, width)) .. (" "):rep(width - #text) end
  term.setCursorPos(x, y)
  term.setTextColor(color or M.color.text)
  term.setBackgroundColor(background or M.color.background)
  term.write(text)
end

-- Clickable areas belong to one screen and are collected anew whenever it is drawn.
function M.area(areas, x, y, width, height, action)
  areas[#areas + 1] = { x = x, y = y, width = width, height = height, action = action }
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

-- Text on a shape that is half a cell larger on both sides, so two cells in total.
function M.pill(x, y, text, color, background, around)
  around = around or M.color.background
  M.text(x, y, "\149", around, background)
  M.text(x + 1, y, text, color, background)
  M.text(x + 1 + #text, y, "\149", background, around)
end

-- Extends a pill by a third of a line upwards, because text sits at the top of its line.
-- Only for places where the line above it is empty.
function M.pillTop(x, y, length, background, around)
  around = around or M.color.background
  M.text(x, y - 1, "\159" .. ("\143"):rep(length), around, background)
  M.text(x + 1 + length, y - 1, "\144", background, around)
end

-- `style` is the name of a color, or nil for a less important button.
function M.button(areas, x, y, text, action, style, around)
  local background = M.color[style or "raised"]
  M.pill(x, y, text, style and M.color.background or M.color.text, background, around)
  M.area(areas, x, y, #text + 2, 1, action)
end

-- A switch, four cells wide.
function M.switch(x, y, on, around)
  local track, knob = on and M.color.good or M.color.raised, on and M.color.text or M.color.dim
  M.text(x, y, "\149", around, on and track or knob)
  M.text(x + 1, y, " ", nil, on and track or knob)
  M.text(x + 2, y, " ", nil, on and knob or track)
  M.text(x + 3, y, "\149", on and knob or track, around)
end

-- Cards -------------------------------------------------------------------
-- Screens consist of rows, see M.list. A row has draw(x, y, width, background) and maybe an
-- `action`. Cards add their color, a margin and the round edges around such rows.

M.BLANK = { draw = function() end }

-- The upper or lower edge of a card. Only two thirds of its height are filled.
function M.edge(x, y, width, upper, background, around)
  around = around or M.color.background
  if upper then
    M.text(x, y, "\135", around, background)
    M.text(x + 1, y, ("\131"):rep(width - 2), around, background)
    M.text(x + width - 1, y, "\139", around, background)
  else
    M.text(x, y, "\139", background, around)
    M.text(x + 1, y, ("\143"):rep(width - 2), background, around)
    M.text(x + width - 1, y, "\135", background, around)
  end
end

-- The lower edge of one card and the upper edge of the next one in a single line.
local function seam(x, y, width, background)
  M.text(x, y, "\157", M.color.background, background)
  M.text(x + 1, y, ("\140"):rep(width - 2), M.color.background, background)
  M.text(x + width - 1, y, "\145", background, M.color.background)
end

-- Adds a card with these rows. `action` makes all of it clickable.
function M.card(rows, content, background, action)
  background = background or M.color.panel
  local last = rows[#rows]
  if last and last.closes == background then
    rows[#rows] = { draw = function(x, y, width) seam(x, y, width, background) end }
  else
    rows[#rows + 1] = { action = action, draw = function(x, y, width) M.edge(x, y, width, true, background) end }
  end
  for _, row in ipairs(content) do
    rows[#rows + 1] = { action = row.action or action, draw = function(x, y, width)
      M.text(x, y, "", nil, background, width)
      row.draw(x + 1, y, width - 2, background)
    end }
  end
  rows[#rows + 1] = { action = action, closes = background, draw = function(x, y, width) M.edge(x, y, width, false, background) end }
end

-- A row with text on both sides. Colors are names from M.color.
function M.line(left, right, leftColor, rightColor, action)
  right = right or ""
  return { action = action, draw = function(x, y, width, background)
    -- Both sides stay readable: a long value may take what the label does not need.
    local value = right:sub(1, math.max(width - 1 - #left, math.floor(width / 2) - 1))
    M.text(x, y, left, M.color[leftColor or "dim"], background, width - (#value > 0 and #value + 1 or 0))
    M.text(x + width - #value, y, value, M.color[rightColor or "text"], background)
  end }
end

-- Adds wrapped text. `width` is the one of the whole list.
function M.paragraph(rows, text, color, width)
  for _, part in ipairs(strings.wrap(text, math.max(1, width - 4))) do rows[#rows + 1] = M.line(part, nil, color) end
end

-- Adds a title above a card. cancel(x, y) may draw a button that is 8 cells wide.
function M.heading(rows, text, cancel)
  rows[#rows + 1] = M.BLANK
  rows[#rows + 1] = { draw = function(x, y, width)
    M.text(x + 1, y, text:upper(), M.color.accent, nil, width - (cancel and 10 or 1))
    if cancel then cancel(x + width - 8, y) end
  end }
end

-- A card in the dark version of a color. `notes` is a list of { text, color }.
function M.notice(rows, notes, width)
  local content = {}
  for _, note in ipairs(notes) do M.paragraph(content, note[1], note[2], width) end
  if #content > 0 then M.card(rows, content, M.soft[notes[1][2]]) end
end

-- Draws rows that never scroll and returns the first free line below them.
function M.rows(x, y, width, rows, maxLines)
  local count = math.min(#rows, maxLines or #rows)
  for index = 1, count do
    M.text(x, y + index - 1, "", nil, nil, width)
    rows[index].draw(x + 1, y + index - 1, width - 2)
  end
  return y + count
end

-- Draws the visible part of a list, with a margin on both sides. `view.scroll` is the
-- number of rows above the visible part. If not everything fits, the right margin becomes a
-- scroll bar with arrows, so touch screens without a mouse wheel work as well.
function M.list(areas, x, y, width, height, rows, view)
  local hidden = math.max(0, #rows - height)
  view.scroll = math.max(0, math.min(view.scroll or 0, hidden))
  for index = 1, height do
    local row, top = rows[view.scroll + index], y + index - 1
    M.text(x, top, "", nil, nil, width)
    if row then
      if row.action then M.area(areas, x + 1, top, width - 2, 1, row.action) end
      row.draw(x + 1, top, width - 2)
    end
  end
  if hidden == 0 then return end
  local right, track = x + width - 1, height - 2
  local size = math.max(1, math.floor(track * height / #rows))
  local first = math.floor((track - size) * view.scroll / hidden + 0.5)
  for index = 0, track - 1 do
    local active = index >= first and index < first + size
    M.text(right, y + 1 + index, "\149", active and M.color.dim or M.color.raised)
  end
  local function arrow(top, symbol, step, possible)
    M.text(right, top, symbol, possible and M.color.accent or M.color.raised)
    if possible then M.area(areas, right, top, 1, 1, function() view.scroll = view.scroll + step end) end
  end
  arrow(y, "\30", 1 - height, view.scroll > 0)
  arrow(y + height - 1, "\31", height - 1, view.scroll < hidden)
end

-- Header ------------------------------------------------------------------

-- A thin line of color along the top of a bar.
function M.gradient(y, width, background)
  local x = 1
  for index, color in ipairs(GRADIENT) do
    local stop = math.floor(width * index / #GRADIENT)
    M.text(x, y, ("\131"):rep(stop - x + 1), color, background)
    x = stop + 1
  end
end

-- Takes M.HEADER lines. `options`:
--   right, color  text on the right and the name of its color
--   dot           whether a dot in the same color comes before it
--   back, areas   what a click on the back button does, and where to add it
function M.header(title, options)
  options = options or {}
  local width, x = term.getSize(), 3
  M.gradient(1, width, M.color.panel)
  M.text(1, 2, "", nil, M.color.panel, width)
  M.text(1, 3, ("\143"):rep(width), M.color.panel)
  if options.back then
    M.button(options.areas, 2, 2, "\27", options.back, "accent", M.color.panel)
    M.area(options.areas, 1, 1, 5, M.HEADER, options.back) -- easier to hit
    x = 6
  end
  local right = options.right or ""
  if options.dot and right ~= "" then right = M.DOT .. " " .. right end
  -- The name matters more, but at least the dot stays.
  local room = width - x - #title - 2
  if #right > room then right = right:sub(1, options.dot and room < #right and 1 or math.max(0, room)) end
  M.text(x, 2, title, M.color.text, M.color.panel, width - x - #right - 2)
  M.text(width - 1 - #right, 2, right, M.color[options.color or "dim"], M.color.panel)
end

return M
