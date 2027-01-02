-- Screen for one device that is controlled from elsewhere: a back button, its name and its
-- settings. Used by the server and by pocket computers.
local Panel = require("lib.panel")
local Remote = require("lib.remote")
local ui = require("lib.ui")
local M = {}
M.__index = M

-- `options` are those of lib/remote.lua, plus
--   name(id)    what to call the device
--   silent(id)  why it does not answer
function M.new(options)
  return setmetatable({ options = options, remote = Remote.new(options), areas = {} }, M)
end

function M:open(id)
  self.remote:open(id)
  self.panel = Panel.new(function(key, value) return self.remote:set(key, value) end)
end

function M:close()
  self.remote:close()
  self.panel = nil
end

function M:id() return self.remote.id end

-- Fills the screen from the top down to `height`.
function M:draw(height)
  local width, remote, panel = term.getSize(), self.remote, self.panel
  local state = remote:state()
  self.areas = {}
  ui.header("        " .. self.options.name(remote.id), state == "ready" and "ONLINE" or "", ui.color.good)
  ui.button(self.areas, 1, 1, " < BACK ", function() self:close() end, ui.color.background, ui.color.accent)
  ui.text(1, 2, "", nil, nil, width)
  local function message(text, color)
    for y = 3, height do ui.text(1, y, "", nil, nil, width) end
    panel:close()
    panel.areas = {}
    ui.paragraph(2, 3, text, color, width - 2, height - 2)
  end
  if state == "loading" then return message("Connecting...", ui.color.dim) end
  if state == "silent" then return message(self.options.silent(remote.id), ui.color.warn) end
  if remote.pending then ui.text(1, 2, " Saving...", ui.color.dim, nil, width) end
  if remote.notice then ui.text(1, 2, " " .. remote.notice, ui.color.bad, nil, width) end
  -- During a rollout, a device may describe itself in a way this release does not know.
  local ok, err = pcall(panel.draw, panel, remote.description, 1, 3, width, height - 2)
  if not ok then message("Cannot be shown: " .. tostring(err), ui.color.bad) end
end

function M:isTyping() return self.panel ~= nil and self.panel:isTyping() end

function M:showCursor() self.panel:showCursor() end

-- Returns whether the event was meant for this screen.
function M:event(event, a, b, c)
  if event == "mouse_click" and ui.click(self.areas, b, c) then return true end
  return self.panel ~= nil and self.panel:event(event, a, b, c)
end

return M
