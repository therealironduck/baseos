-- Notices when devices disappear and when they return. Like the rollout, it only
-- decides: the clock, settings and log come from outside.
local M = {}
M.__index = M

function M.new(options)
  return setmetatable({
    now = options.now, config = options.config, log = options.log, rollout = options.rollout,
    isPaired = options.isPaired,
    -- Nobody could be heard while the server was off, so everyone starts fresh.
    started = options.now(),
  }, M)
end

local function duration(ms)
  local minutes = math.floor(ms / 60000)
  if minutes < 1 then return math.floor(ms / 1000) .. " s" end
  if minutes < 120 then return minutes .. " min" end
  if minutes < 48 * 60 then return math.floor(minutes / 60) .. " h" end
  return math.floor(minutes / 60 / 24) .. " days"
end

-- Seconds a device may be silent, or 0 if it is not watched. Pocket computers turn off
-- whenever their owner leaves the game, so they are only watched on request.
function M:limit(device)
  return device.timeout or (device.program == "pocket" and 0) or self.config.missing_secs
end

function M:tick()
  local now = self.now()
  for id, device in pairs(self.rollout.devices) do
    local seen, limit = device.seen or 0, self:limit(device) * 1000
    if not self.isPaired(id) then
      -- Cannot report until it is paired; the console shows it separately.
    elseif device.missing then
      if seen > device.missing then
        self.log("info", self.rollout:name(id) .. " is back after " .. duration(seen - device.missing))
        device.missing = nil
        self.rollout.dirty = true
      elseif limit == 0 then
        device.missing = nil
        self.rollout.dirty = true
      end
    -- A device that is updating is the rollout's business.
    elseif limit > 0 and not self.rollout.state.inflight[id]
      and now - math.max(seen, self.started) > limit then
      device.missing = seen
      self.rollout.dirty = true
      self.log("alert", self.rollout:name(id) .. " is missing, last seen " .. duration(now - seen) .. " ago")
    end
  end
end

return M
