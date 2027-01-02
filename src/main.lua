-- Entry point of a release, started by the boot loader.
local ctx = ...
local files = require("lib.files")
local lock = require("lib.lock")
local ui = require("lib.ui")

local device = files.loadTable(fs.combine(ctx.base, "device.tbl"))
if not device then error("device.tbl is missing, run the installer again", 0) end
if device.label and os.getComputerLabel() ~= device.label then os.setComputerLabel(device.label) end

-- Also fails when somebody stops BaseOS. The shell needs its normal colors back.
local unguard = lock.guard()
local ok, err = pcall(require("programs." .. device.program), ctx, device)
unguard()
ui.leave()
if not ok then error(err, 0) end
