-- Reads the AE2 stock through an ME Bridge and tells all farms. They ask for the items
-- their rules need, so only those are read. None of this needs the server.
local App = require("lib.app")
local config = require("config")
local group = require("lib.group")
local net = require("lib.net")
local stock = require("lib.stock")

local MAX_ITEMS = 500
local MAX_RESULTS = 20
local CATALOGUE_MS = 60000 -- listing everything is slow, so a search may use an older list

local function now() return os.epoch("utc") end

local function findBridge()
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "me_bridge") then return name end
  end
end

-- AE2 names come as "[Iron Ingot]".
local function cleanName(name)
  return type(name) == "string" and name:gsub("%c", " "):gsub("^%[(.*)%]$", "%1") or nil
end

return function(ctx, device)
  local needs = {}   -- item -> until when somebody needs it
  local farms = {}   -- device -> until when it counts
  local known = {}   -- item -> { count, name }, count is false for an item that does not exist
  local searches = {}
  local catalogue
  local problem, announced, unread = nil, nil, false

  -- Returns the entries for a filter, or nil and what is wrong. Without power, AE2 would
  -- look empty, so that is checked first.
  local function query(filter)
    local bridge = findBridge()
    if not bridge then return nil, "No ME Bridge attached" end
    local ok, online = pcall(peripheral.call, bridge, "isOnline")
    if not ok or not online then return nil, "AE2 is offline" end
    local fine, entries, err = pcall(peripheral.call, bridge, "getItems", filter)
    if not fine then return nil, "ME Bridge: " .. tostring(entries) end
    if type(entries) ~= "table" then return nil, err or "The ME Bridge does not answer" end
    return entries
  end

  local function read(item)
    local entries, err = query({ name = item })
    if err == "ITEM_NOT_FOUND" then known[item] = { count = false } return true end
    if not entries then return nil, err end
    -- One entry per variant, for example for damaged tools.
    local count, name = 0, nil
    for _, entry in pairs(entries) do
      count = count + (tonumber(entry.count) or 0)
      name = name or cleanName(entry.displayName)
    end
    known[item] = { count = count, name = name or known[item] and known[item].name }
    return true
  end

  local function forgetOld()
    local time = now()
    for item, untilTime in pairs(needs) do if time > untilTime then needs[item], known[item] = nil, nil end end
    for id, untilTime in pairs(farms) do if time > untilTime then farms[id] = nil end end
  end

  local function readAll(onlyNew)
    local before, list = problem, {}
    for item in pairs(needs) do if not onlyNew or not known[item] then list[#list + 1] = item end end
    local _, err
    if #list == 0 and not onlyNew then
      -- Nobody needs anything yet, but problems should show up anyway.
      local bridge = findBridge()
      local ok, online = pcall(peripheral.call, bridge or "", "isOnline")
      err = not bridge and "No ME Bridge attached" or not (ok and online) and "AE2 is offline" or nil
    end
    for _, item in ipairs(list) do
      ctx.alive()
      _, err = read(item)
      if err then break end
    end
    if #list > 0 or not onlyNew then problem = err end
    if problem ~= before then os.queueEvent("baseos_status") end
  end

  local function broadcast()
    if group.provider() ~= os.getComputerID() then return end
    local items, names = {}, {}
    for item, entry in pairs(problem and {} or known) do items[item], names[item] = entry.count, entry.name end
    -- After a start, or with a new key, earlier requests are gone or were not understood.
    local started = announced ~= group.id() or nil
    net.toGroup(stock.channel(os.getComputerID()), "stock",
      { t = "stock", body = { items = items, names = names, problem = problem, started = started } })
    announced = group.id()
  end

  local function reader()
    while true do
      forgetOld()
      unread = false
      readAll(false)
      broadcast()
      os.queueEvent("baseos_status")
      local timer = os.startTimer(config.stock_read_secs)
      while true do
        -- Requests may also arrive while reading, when nobody waits for the event.
        while unread do unread = false readAll(true) broadcast() os.queueEvent("baseos_status") end
        local event, a = os.pullEvent()
        if event == "timer" and a == timer then break end
        if event == "peripheral" or event == "peripheral_detach" or event == "baseos_group" then os.cancelTimer(timer) break end
      end
    end
  end

  -- Searching ---------------------------------------------------------------

  local function list()
    if catalogue and now() - catalogue.at < CATALOGUE_MS then return catalogue.items end
    local entries, err = query({})
    if not entries then return nil, err end
    local byItem, items = {}, {}
    for _, entry in pairs(entries) do
      if type(entry.name) == "string" then
        local item = byItem[entry.name]
        if not item then
          item = { id = entry.name, name = cleanName(entry.displayName) or entry.name, count = 0 }
          byItem[entry.name], items[#items + 1] = item, item
        end
        item.count = item.count + (tonumber(entry.count) or 0)
      end
    end
    catalogue = { at = now(), items = items }
    return items
  end

  local function search(text)
    local items, err = list()
    if not items then return { problem = err } end
    local words, found = {}, {}
    for word in text:lower():gmatch("%S+") do words[#words + 1] = word end
    for _, item in ipairs(items) do
      local haystack, matches = (item.name .. " " .. item.id):lower(), true
      for _, word in ipairs(words) do matches = matches and haystack:find(word, 1, true) ~= nil end
      if matches then found[#found + 1] = item end
    end
    -- Short names first: "Iron Ingot" before "Block of Raw Iron Ingots".
    table.sort(found, function(a, b)
      if #a.name ~= #b.name then return #a.name < #b.name end
      if a.name ~= b.name then return a.name < b.name end
      return a.id < b.id
    end)
    local results = {}
    for index = 1, math.min(#found, MAX_RESULTS) do results[index] = found[index] end
    return { items = results, more = #found > MAX_RESULTS and #found - MAX_RESULTS or nil }
  end

  local function searcher()
    while true do
      while #searches == 0 do os.pullEvent("baseos_search") end
      local job = table.remove(searches, 1)
      net.toGroup(net.channel(job.from), job.from, { t = "found", id = job.id, body = search(job.text) })
    end
  end

  -- Requests ----------------------------------------------------------------

  local function listen()
    local own = os.getComputerID()
    while true do
      local _, _, channel, _, raw = os.pullEvent("modem_message")
      local message = channel == net.channel(own) and net.fromGroup(raw, own)
      local body = message and message.body
      if type(body) ~= "table" then
        -- not for this program
      elseif message.t == "want" and type(body.items) == "table" then
        local untilTime, count = now() + config.stock_secs * 1500, 0
        for _ in pairs(needs) do count = count + 1 end
        farms[message.from] = untilTime
        for _, item in pairs(body.items) do
          if type(item) == "string" and (needs[item] or count < MAX_ITEMS) then
            if not needs[item] then count = count + 1 end
            needs[item] = untilTime
            unread = unread or not known[item]
          end
        end
        if unread then os.queueEvent("baseos_want") end
      elseif message.t == "search" and type(body.text) == "string" and #searches < 20 then
        searches[#searches + 1] = { from = message.from, id = message.id, text = body.text }
        os.queueEvent("baseos_search")
      end
    end
  end

  local function count(list)
    local total = 0
    for _ in pairs(list) do total = total + 1 end
    return total
  end

  local function status()
    local provider = group.provider()
    if problem then return { text = "ERROR", color = "bad", reason = problem, alert = problem } end
    if not provider then return { text = "WAITING", color = "warn", reason = "Waiting for the server" } end
    if provider ~= os.getComputerID() then
      return { text = "NOT USED", color = "warn", reason = "Computer #" .. provider .. " already reads the stock" }
    end
    return { text = "READY", color = "good", reason = "Reads the AE2 stock for all farms" }
  end

  group.load(ctx.base)
  local app = App.new(ctx, device, {
    status = status, always = true, stock = true,
    info = function()
      return { { "Items watched", tostring(count(needs)) }, { "Farms with stock rules", tostring(count(farms)) } }
    end,
  })
  parallel.waitForAny(reader, searcher, listen, app:tasks())
end
