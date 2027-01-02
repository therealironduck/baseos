-- The AE2 stock as a farm sees it. The storage computer sends it directly, so it also
-- arrives while the server is down. See programs/storage.lua for the other side.
local config = require("config")
local group = require("lib.group")
local net = require("lib.net")
local M = {}
M.__index = M

local SEARCH_MS = 15000 -- listing a large storage takes a while

-- All farms listen on one channel, outside the range of net.channel().
function M.channel(id) return 60000 + id % 5000 end

-- onGain(amount) hears about every increase of a needed item.
function M.new(onGain)
  return setmetatable({ items = {}, onGain = onGain, nextAsk = 0, count = 0 }, M)
end

local function now() return os.epoch("utc") end

-- Sets the items to keep track of, as a list of IDs.
function M:need(list)
  local items, changed = {}, false
  for _, id in ipairs(list) do
    items[id] = self.items[id]
    if not items[id] then items[id], changed = { since = now() }, true end
  end
  self.items = items
  if changed then
    self.nextAsk = 0
    os.queueEvent("baseos_group")
  end
end

-- Returns the amount of an item, or nil and the reason. The third value is true if the
-- amount is only not known yet or anymore, and it is too early to call that a problem.
function M:read(id)
  local item, limit = self.items[id], config.stock_secs * 1000
  if not group.provider() then return nil, "There is no storage computer" end
  if not item then return nil, "Checking the stock", true end
  if item.count == false then return nil, "AE2 does not know " .. id end
  if now() - (item.at or item.since) > limit then
    local silent = now() - (self.heard or 0) > limit
    return nil, not silent and self.problem or "The storage computer does not answer"
  end
  if not item.count then return nil, "Checking the stock", true end
  return item.count
end

function M:name(id) return self.items[id] and self.items[id].name end

function M:receive(body)
  if type(body.items) ~= "table" or type(body.names) ~= "table" then return end
  self.heard = now()
  local changed = false
  self.problem = type(body.problem) == "string" and body.problem or nil
  for id, item in pairs(self.items) do
    local count = body.items[id]
    if type(count) == "number" or count == false then
      if count and item.count and count > item.count then self.onGain(count - item.count) end
      changed = changed or item.count ~= count
      item.count, item.at = count, self.heard
      if type(body.names[id]) == "string" then item.name = body.names[id]:sub(1, 40) end
    end
  end
  if changed then os.queueEvent("baseos_status") end
  -- It restarted and forgot what is needed. Not all farms should answer at once.
  if body.started then self.nextAsk = now() + math.random(0, 3000) end
  os.queueEvent("baseos_control")
end

-- Searching ---------------------------------------------------------------

function M:search(text)
  self.count = self.count + 1
  self.query = { id = self.count, text = text, at = now(), searching = true }
  local provider = group.provider()
  if provider then
    net.toGroup(net.channel(provider), provider, { t = "search", id = self.count, body = { text = text } })
  end
end

function M:receiveResults(message)
  local query, body = self.query, message.body
  if not query or message.id ~= query.id or type(body) ~= "table" then return end
  query.searching, query.problem = nil, type(body.problem) == "string" and body.problem or nil
  query.more = type(body.more) == "number" and body.more or nil
  query.items = {}
  for _, entry in ipairs(type(body.items) == "table" and body.items or {}) do
    if type(entry) == "table" and type(entry.id) == "string" and type(entry.name) == "string" then
      query.items[#query.items + 1] = { id = entry.id, name = entry.name:sub(1, 40), count = tonumber(entry.count) or 0 }
    end
  end
  os.queueEvent("baseos_status")
end

-- Main --------------------------------------------------------------------

function M:ask(provider)
  local list = {}
  for id in pairs(self.items) do list[#list + 1] = id end
  if #list > 0 then net.toGroup(net.channel(provider), provider, { t = "want", body = { items = list } }) end
  self.nextAsk = now() + config.stock_secs * 500
end

function M:run()
  local own = os.getComputerID()
  while true do
    local provider = group.provider()
    if provider then
      net.open(net.channel(own))
      net.open(M.channel(provider))
      -- A new key may mean a new storage computer, which knows nothing about this farm.
      if self.group ~= group.id() then self.group, self.nextAsk = group.id(), 0 end
      if now() >= self.nextAsk then self:ask(provider) end
    end
    local query = self.query
    if query and query.searching and now() - query.at > SEARCH_MS then
      query.searching, query.problem = nil, "The storage computer does not answer"
      os.queueEvent("baseos_status")
    end
    local timer = os.startTimer(1)
    while true do
      local event, a, channel, _, raw = os.pullEvent()
      if event == "timer" and a == timer then break end
      if event == "baseos_group" then os.cancelTimer(timer) break end
      if event == "modem_message" and provider and type(raw) == "table" and raw.from == provider then
        if channel == M.channel(provider) then
          local message = net.fromGroup(raw, "stock")
          if message and message.t == "stock" and type(message.body) == "table" then self:receive(message.body) end
        elseif channel == net.channel(own) then
          local message = net.fromGroup(raw, own)
          if message and message.t == "found" then self:receiveResults(message) end
        end
      end
    end
  end
end

return M
