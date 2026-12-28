-- Entry point of a release, started by the boot loader.
local ctx = ...
local files = require("lib.files")

local device = files.loadTable(fs.combine(ctx.base, "device.tbl"))
if not device then error("device.tbl is missing, run the installer again", 0) end
if device.label and os.getComputerLabel() ~= device.label then os.setComputerLabel(device.label) end

require("programs." .. device.program)(ctx, device)
