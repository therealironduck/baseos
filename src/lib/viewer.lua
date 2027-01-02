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
  local top = ui.HEADER + 1
  self.areas = {}
  local online = state == "ready"
  ui.header(self.options.name(remote.id), {
    right = online and (remote.pending and "SAVING" or "ONLINE") or "", color = remote.pending and "accent" or "good",
    dot = true, back = function() self:close() end, areas = self.areas,
  })
  local function message(text, color)
    for y = top, height do ui.text(1, y, "", nil, nil, width) end
    panel:close()
    panel.areas = {}
    local rows = {}
    ui.notice(rows, { { text, color } }, width)
    ui.rows(1, top, width, rows, height - top + 1)
  end
  if state == "loading" then return message("Connecting...", "accent") end
  if state == "silent" then return message(self.options.silent(remote.id), "warn") end
  -- During a rollout, a device may describe itself in a way this release does not know.
  local ok, err = pcall(panel.draw, panel, remote.description, 1, top, width, height - top + 1, remote.notice)
  if not ok then message("Cannot be shown: " .. tostring(err), "bad") end
end

function M:isTyping() return self.panel ~= nil and self.panel:isTyping() end

function M:showCursor() self.panel:showCursor() end

-- Returns whether the event was meant for this screen.
function M:event(event, a, b, c)
  if event == "mouse_click" and ui.click(self.areas, b, c) then return true end
  return self.panel ~= nil and self.panel:event(event, a, b, c)
end

return M
