-- Shared look of all BaseOS screens.
local M = {}

M.color = {
  background = colors.black, panel = colors.gray, text = colors.white, dim = colors.lightGray,
  accent = colors.cyan, good = colors.lime, warn = colors.orange, bad = colors.red,
}

function M.setup()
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

function M.header(title, right, rightColor)
  local width = term.getSize()
  M.text(1, 1, " " .. title, M.color.accent, M.color.panel, width)
  if right then
    right = right:sub(1, math.max(0, width - #title - 4))
    M.text(width - #right, 1, right, rightColor or M.color.dim, M.color.panel)
  end
end

return M
