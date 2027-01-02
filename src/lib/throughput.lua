-- How much a farm produces. Either a watched chest or drawer counts, where every increase
-- is production, or the change of the AE2 stock. BaseOS never moves the items itself.
local M = {}
M.__index = M

local WINDOW, MIN_TIME = 10 * 60 * 1000, 60 * 1000

-- The average of the last ten minutes.
function M.new(now) return setmetatable({ since = now, gains = {} }, M) end

function M:add(now, amount) self.gains[#self.gains + 1] = { at = now, amount = amount } end

function M:perHour(now)
  while self.gains[1] and now - self.gains[1].at > WINDOW do table.remove(self.gains, 1) end
  local total = 0
  for _, gain in ipairs(self.gains) do total = total + gain.amount end
  return total / math.max(MIN_TIME, math.min(WINDOW, now - self.since)) * 3600000
end

-- Inventories as options of a setting. Nothing chosen means the AE2 stock.
function M.options()
  local list = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "inventory") then list[#list + 1] = { name, (name:gsub("^[%w_]+:", ""):gsub("_", " ")) } end
  end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  table.insert(list, 1, { "", "AE2 stock" })
  return list
end

-- The number of items in an inventory, or nil if it is gone.
function M.count(name)
  if not peripheral.hasType(name, "inventory") then return nil end
  local ok, items = pcall(peripheral.call, name, "list")
  if not ok or type(items) ~= "table" then return nil end
  local total = 0
  for _, item in pairs(items) do total = total + (item.count or 0) end
  return total
end

return M
