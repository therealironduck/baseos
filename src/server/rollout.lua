-- Decides which device gets which version. This module only makes decisions: it does
-- no networking and gets its clock, settings and log from outside, so tests can run it.
--
-- `target` is the version everybody should have. Devices are compared with it whenever
-- they report, so computers that were offline catch up without extra bookkeeping.
--
-- Phases: server -> first -> rest -> idle
--   server  the server updates itself and checks that it still works
--   first   one device per program updates; any failure returns everyone to `previous`
--   rest    all other devices, a few at a time
--   revert  everyone returns to the previous version
local M = {}
M.__index = M

local RETRYABLE = { unconfirmed = true, no_contact = true }

function M.new(options)
  local self = setmetatable({
    now = options.now, config = options.config, log = options.log,
    devices = options.devices or {}, state = options.state, dirty = false,
  }, M)
  if not self.state then
    self.state = { target = options.version, phase = "idle", inflight = {}, approved = {}, bad = {} }
    self.dirty = true
  end
  -- Time passed while the server was off must not count as a failed update.
  for id in pairs(self.state.inflight) do
    self.state.inflight[id] = self.now() + self.config.update_secs * 1000
  end
  return self
end

local function short(version) return version and version:sub(1, 7) or "none" end

function M:name(id)
  local device = self.devices[id]
  return (device and device.label or "Computer") .. " (#" .. id .. ")"
end

function M:isOnline(device)
  return device.seen ~= nil and self.now() - device.seen < self.config.online_secs * 1000
end

function M:onlineCount()
  local count = 0
  for _, device in pairs(self.devices) do if self:isOnline(device) then count = count + 1 end end
  return count
end

function M:inflightCount()
  local count = 0
  for _ in pairs(self.state.inflight) do count = count + 1 end
  return count
end

function M:start(version, force)
  local state = self.state
  if state.phase ~= "idle" then return nil, "an update is already running" end
  if state.target == version then return nil, "already up to date (" .. short(version) .. ")" end
  if state.bad[version] and not force then
    return nil, short(version) .. " failed before: " .. state.bad[version] .. ". Push a fix or use 'update force'"
  end
  state.previous, state.target = state.target, version
  state.phase, state.first, state.inflight, state.approved = "server", nil, {}, {}
  state.failures, state.bad[version], state.problem = 0, nil, nil
  state.expectDevices = self:onlineCount() > 0
  for _, device in pairs(self.devices) do device.failed, device.retried = nil, nil end
  self.dirty = true
  self.log("info", "Update " .. short(version) .. " started")
  return true
end

-- `logged` means the reason is already in the log and need not be repeated.
function M:revert(reason, requested, logged)
  local state = self.state
  if not state.previous then
    state.phase, state.inflight = "idle", {}
    self.dirty = true
    self.log("alert", "No previous version to return to: " .. reason)
    return nil, "there is no previous version"
  end
  local bad = state.target
  -- Kept until the next update, because the server itself restarts during a revert.
  state.problem = not requested and "Update " .. short(bad) .. " failed, back on " .. short(state.previous) or nil
  if not requested then state.bad[bad] = reason end
  state.target, state.previous = state.previous, bad
  state.phase, state.first, state.inflight, state.failures = "revert", nil, {}, 0
  for _, device in pairs(self.devices) do device.failed, device.retried = nil, nil end
  self.dirty = true
  self.log(requested and "info" or "alert",
    "Returning to " .. short(state.target) .. ((requested or logged) and "" or ": " .. reason))
  return true
end

function M:rollback()
  local phase = self.state.phase
  if phase == "revert" then return nil, "already returning to the previous version" end
  return self:revert("requested", true)
end

-- The server runs the target version and has checked itself.
function M:serverReady(version)
  local state = self.state
  if version ~= state.target or state.phase ~= "server" then return end
  local byProgram = {}
  for id, device in pairs(self.devices) do
    if self:isOnline(device) and device.version ~= state.target and device.updates ~= "manual" then
      local best = byProgram[device.program]
      if not best or id < best then byProgram[device.program] = id end
    end
  end
  state.first = {}
  for _, id in pairs(byProgram) do
    state.first[id] = "pending"
    -- The clock starts now, so a device that disappears cannot block the rollout.
    state.inflight[id] = self.now() + self.config.update_secs * 1000
  end
  state.phase = next(state.first) and "first" or "rest"
  self.dirty = true
  self.log("info", "Server runs " .. short(version))
end

function M:serverFailed(version, reason)
  if version ~= self.state.target then return end
  if self.state.phase == "server" then
    self:revert("server: " .. reason)
  elseif self.state.phase == "revert" and self.serverProblem ~= version then
    self.serverProblem = version
    self.log("alert", "Server could not return to " .. short(version) .. ": " .. reason)
  end
end

local function countDevices(devices)
  local count = 0
  for _ in pairs(devices) do count = count + 1 end
  return count
end

function M:fail(id, reason, temporary)
  local state, device = self.state, self.devices[id]
  state.inflight[id] = nil
  device.failed = { version = state.target, reason = reason, temporary = temporary }
  self.dirty = true
  self.log("alert", self:name(id) .. " update failed: " .. reason)
  if state.first and state.first[id] == "pending" and state.phase == "first" then
    self:revert(self:name(id) .. ": " .. reason, false, true)
  elseif state.phase == "rest" then
    state.failures = (state.failures or 0) + 1
    if state.failures >= math.max(3, math.ceil(countDevices(self.devices) * 0.2)) then
      self:revert(state.failures .. " devices failed")
    end
  end
end

function M:mayUpdate(id, device)
  local state = self.state
  if device.trial or device.version == state.target or state.phase == "server" then return false end
  if device.failed and device.failed.version == state.target then return false end
  if state.phase == "first" and not (state.first and state.first[id]) then return false end
  if device.updates == "manual" and state.phase ~= "revert" and not state.approved[id] then return false end
  return state.inflight[id] ~= nil or self:inflightCount() < self.config.parallel_updates
end

-- Handles a device report and returns the version it should install, if any.
function M:hello(id, info)
  local state = self.state
  local device = self.devices[id]
  if not device then
    device = {}
    self.devices[id] = device
    self.log("info", tostring(info.label or "Computer") .. " (#" .. id .. ") connected for the first time")
    self.dirty = true
  end
  for _, field in ipairs({ "program", "label", "updates", "version", "loader", "paired" }) do
    if device[field] ~= info[field] then device[field] = info[field] self.dirty = true end
  end
  device.trial = info.trial or nil
  device.seen = self.now()
  if device.failed and device.failed.temporary then device.failed = nil end

  if not device.trial and device.version == state.target then
    if state.inflight[id] then
      state.inflight[id] = nil
      self.dirty = true
      self.log("info", self:name(id) .. " runs " .. short(state.target))
    end
    device.failed = nil
    if state.first and state.first[id] == "pending" then
      state.first[id] = "done"
      self.dirty = true
    end
  end

  local failed = info.failed
  if type(failed) == "table" and failed.at ~= device.failedAt then
    device.failedAt = failed.at
    self.dirty = true
    if failed.version == state.target and state.phase ~= "server" then
      if RETRYABLE[failed.code] and state.phase ~= "first" and device.retried ~= state.target then
        device.retried = state.target
        state.inflight[id] = nil
        self.log("info", self:name(id) .. " will try again: " .. tostring(failed.reason))
      else
        self:fail(id, tostring(failed.reason))
      end
    end
  end

  if self:mayUpdate(id, device) then
    if not state.inflight[id] then
      state.inflight[id] = self.now() + self.config.update_secs * 1000
      self.dirty = true
    end
    return state.target
  end
  return nil
end

-- A device that is downloading does not report, but it is not offline either.
function M:touch(id)
  if self.devices[id] then self.devices[id].seen = self.now() end
end

function M:tick()
  local state = self.state
  local overdue = {}
  for id, deadline in pairs(state.inflight) do
    if self.now() > deadline then overdue[#overdue + 1] = id end
  end
  for _, id in ipairs(overdue) do
    if state.inflight[id] then self:fail(id, "did not come back in time", true) end
  end

  if state.phase == "first" then
    for _, result in pairs(state.first) do if result == "pending" then return end end
    state.phase = "rest"
    self.dirty = true
    self.log("info", "First devices are fine, updating the rest")
  elseif state.phase == "rest" or state.phase == "revert" then
    local updated, failed, later = 0, 0, 0
    for id, device in pairs(self.devices) do
      if device.version == state.target and not device.trial then updated = updated + 1
      elseif device.failed and device.failed.version == state.target then failed = failed + 1
      elseif not self:isOnline(device) and not state.inflight[id] then later = later + 1
      elseif device.updates == "manual" and state.phase ~= "revert" and not state.approved[id] then
        later = later + 1
      else return end
    end
    state.phase = "idle"
    self.dirty = true
    self.log("info", ("Finished %s: %d updated, %d failed, %d later")
      :format(short(state.target), updated, failed, later))
  end
end

function M:approve(id)
  if not self.devices[id] then return nil, "unknown device" end
  self.state.approved[id] = true
  self.dirty = true
  return true
end

function M:retry(id)
  local device = self.devices[id]
  if not device then return nil, "unknown device" end
  device.failed, device.retried = nil, nil
  self.dirty = true
  return true
end

-- Removes a computer that no longer exists.
function M:forget(id)
  if not self.devices[id] then return nil, "unknown device" end
  self.devices[id], self.state.inflight[id], self.state.approved[id] = nil, nil, nil
  if self.state.first then self.state.first[id] = nil end
  self.dirty = true
  return true
end

function M:describe(device)
  local target = self.state.target
  if device.missing then return "missing", "bad" end
  if not self:isOnline(device) then return "offline", "dim" end
  if device.trial then return "testing", "accent" end
  if device.version == target then
    if not device.paired then return "unpaired", "warn" end
    return "ok", "good"
  end
  if device.failed and device.failed.version == target then return "failed", "bad" end
  if device.updates == "manual" and self.state.phase ~= "revert" then return "approve?", "warn" end
  return "outdated", "warn"
end

return M
