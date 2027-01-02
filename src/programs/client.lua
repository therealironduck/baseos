-- Basic client: stays connected, keeps itself up to date and shows its status.
local App = require("lib.app")

return function(ctx, device)
  local app = App.new(ctx, device)
  parallel.waitForAny(app:tasks())
end
