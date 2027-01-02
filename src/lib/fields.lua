-- Settings described as data, so that every screen can show and check them.
--
-- A field has an `id`, a `label` and a `kind`:
--   switch  on or off
--   number  with optional `min`, `max` and `unit`, and `whole` for whole numbers only
--   text    with an optional `max` length
--   secret  text that is never shown again, for passwords
--   choice  with `options`, a list of { value, text }
--   search  picks an item, by its ID or as { search = text }, which fills `query`:
--           { text, searching, problem, items = { { id, name, count } }, more }
--   action  a button, its value is always true
--   heading only shows its `value`
-- A field with `disabled` cannot be used, and that text says why. `symbol` is shown instead
-- of the value.
local M = {}

local MAX_TEXT = 30
local MIN_SECRET, MAX_SECRET = 4, 50

local function option(field, value)
  for _, entry in ipairs(field.options) do if entry[1] == value then return entry end end
end

-- Whether this is a complete item ID such as "minecraft:iron_ingot".
function M.isItem(text)
  return type(text) == "string" and #text <= 100 and text:find("^[%l%d_%-%.]+:[%l%d_%-%./]+$") ~= nil
end

-- A short number: 950, 12500 and 1.3M
function M.amount(value)
  if value >= 1e9 then return ("%.1fG"):format(value / 1e9) end
  if value >= 1e6 then return ("%.1fM"):format(value / 1e6) end
  if value >= 1e5 then return ("%.0fk"):format(value / 1e3) end
  return ("%.0f"):format(value)
end

-- Returns the value to store, or nil and what is wrong with it. Accepts numbers as typed.
function M.check(field, value)
  if field.kind == "switch" then
    if type(value) ~= "boolean" then return nil, "must be on or off" end
    return value
  elseif field.kind == "number" then
    value = tonumber(value)
    if not value or value ~= value or math.abs(value) == math.huge then return nil, "must be a number" end
    if field.whole and value % 1 ~= 0 then return nil, "must be a whole number" end
    if field.min and value < field.min then return nil, "must be at least " .. field.min end
    if field.max and value > field.max then return nil, "must be at most " .. field.max end
    return value
  elseif field.kind == "text" then
    if type(value) ~= "string" then return nil, "must be text" end
    value = value:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local max = field.max or MAX_TEXT
    if value == "" then return nil, "must not be empty" end
    if #value > max then return nil, "must have at most " .. max .. " characters" end
    return value
  elseif field.kind == "secret" then
    if type(value) ~= "string" or value:find("%c") then return nil, "must be text" end
    if #value < MIN_SECRET then return nil, "must have at least " .. MIN_SECRET .. " characters" end
    if #value > MAX_SECRET then return nil, "must have at most " .. MAX_SECRET .. " characters" end
    return value
  elseif field.kind == "choice" then
    if not option(field, value) then return nil, "is not available" end
    return value
  elseif field.kind == "search" then
    if type(value) == "table" then
      local text, problem = M.check({ kind = "text" }, value.search)
      if not text then return nil, problem end
      return { search = text }
    end
    if not M.isItem(value) then return nil, "must be the ID of an item" end
    return value
  elseif field.kind == "action" then
    return true
  end
  return nil, "cannot be changed here"
end

-- The value as people should read it.
function M.show(field)
  if field.disabled then return field.disabled end
  if field.symbol then return field.symbol end
  if field.kind == "secret" then return "change" end
  if field.kind == "search" or field.kind == "action" or field.value == nil then return "" end
  if field.kind == "switch" then return field.value and "yes" or "no" end
  if field.kind == "number" then return ("%.14g"):format(field.value) .. (field.unit and " " .. field.unit or "") end
  if field.kind == "choice" then
    local entry = option(field, field.value)
    -- For example a relay that was removed after it had been chosen.
    return entry and entry[2] or tostring(field.value) .. " (missing)"
  end
  return tostring(field.value)
end

return M
