-- Settings described as data, so that every screen can show and check them.
--
-- A field has an `id`, a `label` and a `kind`:
--   switch  on or off
--   number  with optional `min`, `max` and `unit`
--   text    with an optional `max` length
--   choice  with `options`, a list of { value, text }
local M = {}

local MAX_TEXT = 30

local function option(field, value)
  for _, entry in ipairs(field.options) do if entry[1] == value then return entry end end
end

-- Returns the value to store, or nil and what is wrong with it. Accepts numbers as typed.
function M.check(field, value)
  if field.kind == "switch" then
    if type(value) ~= "boolean" then return nil, "must be on or off" end
    return value
  elseif field.kind == "number" then
    value = tonumber(value)
    if not value or value ~= value or math.abs(value) == math.huge then return nil, "must be a number" end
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
  elseif field.kind == "choice" then
    if not option(field, value) then return nil, "is not available" end
    return value
  end
  return nil, "cannot be changed here"
end

-- The value as people should read it.
function M.show(field)
  if field.kind == "switch" then return field.value and "yes" or "no" end
  if field.kind == "number" then return tostring(field.value) .. (field.unit and " " .. field.unit or "") end
  if field.kind == "choice" then
    local entry = option(field, field.value)
    -- For example a relay that was removed after it had been chosen.
    return entry and entry[2] or tostring(field.value) .. " (missing)"
  end
  return tostring(field.value)
end

return M
