-- Basic client: stays connected, keeps itself up to date and shows its status.
-- Farm and door programs will build on this.
local link = require("lib.link")
local ui = require("lib.ui")

local function draw(ctx, device, status)
  local width = term.getSize()
  local connected = status.connected
  ui.header("BASEOS", connected and "ONLINE" or "OFFLINE", connected and ui.color.good or ui.color.warn)
  local function row(y, name, value, color)
    ui.text(2, y, name, ui.color.dim)
    ui.text(11, y, value, color, nil, width - 11)
  end
  row(3, "Name", device.label or ("Computer " .. os.getComputerID()))
  row(4, "Program", device.program)
  row(5, "Version", ctx.version:sub(1, 7) .. (ctx.trial and " (testing)" or ""))
  row(6, "Server", connected and "connected" or (status.problem or "connecting..."),
    connected and ui.color.good or ui.color.warn)
  row(7, "ID", "#" .. os.getComputerID(), ui.color.accent)
  row(9, "", status.activity or "", ui.color.accent)
  if ctx.failed then
    row(9, "Problem", "update " .. ctx.failed.version:sub(1, 7) .. " failed", ui.color.bad)
  end
end

return function(ctx, device)
  error("deliberately broken for the rollback test", 0)
  local status = {}
  ui.setup()
  parallel.waitForAny(
    function() link.run(ctx, device, status) end,
    function()
      while true do
        draw(ctx, device, status)
        os.pullEvent("baseos_status")
      end
    end
  )
end
