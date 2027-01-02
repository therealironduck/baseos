-- Project-wide defaults. Every value can be overridden on one computer with
-- `set baseos.<name> <value>`.
local defaults = {
  repo = "therealironduck/baseos",
  branch = "main",
  api_url = "https://api.github.com",
  raw_url = "https://raw.githubusercontent.com",
  hello_secs = 15,      -- how often a device reports to the server
  online_secs = 40,     -- a device counts as online this long after its last message
  missing_secs = 120,   -- a device raises an alert after being silent for this long
  update_secs = 240,    -- how long a device may take to update before it counts as failed
  stock_read_secs = 10, -- how often the storage computer reads the AE2 stock
  stock_secs = 120,     -- a farm does not trust amounts that are older than this
  lock_secs = 300,      -- the server locks its screen after this long without input
  parallel_updates = 8, -- devices updating at the same time after the first group
}

return setmetatable({}, {
  __index = function(_, name)
    local value = settings.get("baseos." .. name)
    if value == nil then return defaults[name] end
    if type(defaults[name]) == "number" then return tonumber(value) or defaults[name] end
    return value
  end,
})
