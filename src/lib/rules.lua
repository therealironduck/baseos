-- Rules that decide whether a farm is wanted, and the settings to edit them.
--
-- A farm stores them as a list. Each rule has a `type`, so other kinds can follow:
--   { type = "stock", item = "minecraft:iron_ingot", name = "Iron Ingot", start = 1000, stop = 2000 }
-- A stock rule turns on below `start` and off again at `stop`.
local fields = require("lib.fields")
local group = require("lib.group")
local M = {}

local MAX_RULES, MAX_AMOUNT = 20, 1e9
M.STOP, M.KEEP, M.RUN = "stop", "keep", "run"

-- Decides without any I/O. `options`:
--   all       every rule has to be on, instead of any
--   unknown   what to do if the stock cannot be read: M.STOP, M.KEEP or M.RUN
--   low       which items are low, kept between calls and changed here
--   read      function(item) like in lib/stock.lua
-- Returns whether the farm is wanted, the reason, and an alert if the stock is unknown.
function M.evaluate(rules, options)
  if #rules == 0 then return true, "Always runs while switched on" end
  local low, problem, checking, on, off = options.low, nil, nil, nil, nil
  for _, rule in ipairs(rules) do
    local count, why, early
    if rule.type == "stock" then count, why, early = options.read(rule.item)
    else why = "This rule needs a newer version" end
    if count then
      if count < rule.start then low[rule.item] = true elseif count >= rule.stop then low[rule.item] = nil end
    elseif early then checking = checking or why
    else problem = problem or why end
    if low[rule.item or ""] then
      on = on or { count and ("%s: %s / %s"):format(rule.name, fields.amount(count), fields.amount(rule.stop)) }
    else
      off = off or { count and ("%s: %s, starts below %s"):format(rule.name, fields.amount(count), fields.amount(rule.start)) }
    end
  end
  local wanted
  if options.all then wanted = not off else wanted = on ~= nil end
  if problem and options.unknown == M.STOP then wanted = false end
  if problem and options.unknown == M.RUN then wanted = true end
  return wanted, problem or checking or (wanted and on or off)[1], problem
end

-- "minecraft:iron_ingot" -> "Iron Ingot", until AE2 tells the real name.
function M.guessName(id)
  return (id:gsub("^.*[:/]", ""):gsub("_", " "):gsub("(%a)(%a*)", function(a, b) return a:upper() .. b end))
end

-- The settings as an entry for the list of a program, see lib/app.lua.
function M.settings(stock)
  local function change(app, item, edit)
    local rules = {}
    for _, rule in ipairs(app:get("rules")) do
      local copy = {}
      for key, value in pairs(rule) do copy[key] = value end
      if copy.item ~= item or edit(copy) ~= false then rules[#rules + 1] = copy end
    end
    app:store("rules", rules)
  end

  local function add(app, value)
    if type(value) == "table" then stock:search(value.search) return end
    local rules, name = app:get("rules"), nil
    if #rules >= MAX_RULES then return "There are already " .. MAX_RULES .. " items" end
    for _, rule in ipairs(rules) do if rule.item == value then return "This item is already in the list" end end
    for _, entry in ipairs(stock.query and stock.query.items or {}) do if entry.id == value then name = entry.name end end
    local new = { table.unpack(rules) }
    new[#new + 1] = { type = "stock", item = value, name = name or M.guessName(value), start = 1000, stop = 2000 }
    app:store("rules", new)
    stock.query = nil
  end

  return { list = function(app)
    local rules = app:get("rules")
    local list = { { id = "rules_title", kind = "heading", title = true, label = "STOCK RULES" } }
    for _, rule in ipairs(rules) do
      -- Rules of a later version are kept, but cannot be shown.
      local item = rule.type == "stock" and rule.item or "?"
      local count, why = stock:read(item)
      list[#list + 1] = { id = "item " .. item, kind = "heading", label = rule.name or "Unknown rule",
        get = function() return count and fields.amount(count) .. " in stock" or why end }
      -- Moving one amount past the other takes that one along, instead of refusing it.
      list[#list + 1] = { id = "start " .. item, kind = "number", label = "  Start below", min = 1, max = MAX_AMOUNT, whole = true,
        get = function() return rule.start end,
        set = function(value) change(app, item, function(copy) copy.start, copy.stop = value, math.max(value, copy.stop) end) end }
      list[#list + 1] = { id = "stop " .. item, kind = "number", label = "  Stop at", min = 1, max = MAX_AMOUNT, whole = true,
        get = function() return rule.stop end,
        set = function(value) change(app, item, function(copy) copy.stop, copy.start = value, math.min(value, copy.start) end) end }
      list[#list + 1] = { id = "remove " .. item, kind = "action", label = "  Remove",
        set = function() change(app, item, function() return false end) end }
      if item == "?" then for _ = 1, 3 do table.remove(list) end end
    end
    list[#list + 1] = { id = "add_item", kind = "search", label = "Add item",
      disabled = not group.provider() and "needs a storage computer" or nil,
      query = stock.query, set = function(value) return add(app, value) end }
    if #rules > 1 then
      list[#list + 1] = { id = "combine", kind = "choice", label = "Run when", default = "any",
        options = { { "any", "any item is low" }, { "all", "all items are low" } } }
    end
    if #rules > 0 then
      list[#list + 1] = { id = "unknown", kind = "choice", label = "Stock unknown", default = M.STOP,
        options = { { M.STOP, "stop" }, { M.KEEP, "stay as it was" }, { M.RUN, "run" } } }
    end
    return list
  end }
end

return M
