-- BaseOS boot loader. Installed once as /startup.lua and NOT touched by updates:
-- if this file breaks, the computer has to be visited. Keep it small and boring.
--
-- It starts the active release and guards it:
--   * A new release is on trial until it calls ctx.confirm(). If it crashes twice,
--     or does not confirm in time, the previous release is restored.
--   * A confirmed release that keeps crashing also falls back to the previous one.
--   * A release that stops calling ctx.alive() is treated as hung and restarted.

local LOADER_VERSION = 1
local BASE = "/baseos"
local STATE = BASE .. "/boot.tbl"
local RELEASES = BASE .. "/releases"

local function setting(name, default)
  local value = tonumber(settings.get("baseos." .. name))
  return value or default
end

local CONFIRM_SECS = setting("confirm_secs", 90)
local HANG_SECS = setting("hang_secs", 120)
local STABLE_SECS = setting("stable_secs", 120)
local RETRY_SECS = setting("retry_secs", 5)
local MAX_TRIES = 2
local MAX_CRASHES = 4

local function readTable(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local file = fs.open(path, "r")
  if not file then return nil end
  local text = file.readAll()
  file.close()
  local value = textutils.unserialize(text or "")
  return type(value) == "table" and value or nil
end

local function usable(version)
  return type(version) == "string" and fs.exists(fs.combine(RELEASES, version, "main.lua"))
end

-- The state is written to a second file first, so a crash at any point leaves
-- one complete copy behind.
local function saveState(state)
  local file = assert(fs.open(STATE .. ".new", "w"))
  file.write(textutils.serialize(state))
  file.close()
  if fs.exists(STATE) then fs.delete(STATE) end
  fs.move(STATE .. ".new", STATE)
end

local function loadState()
  local state = readTable(STATE) or readTable(STATE .. ".new") or {}
  if usable(state.active) then return state end
  if usable(state.previous) then
    return { active = state.previous, failed = state.failed }
  end
  if fs.isDir(RELEASES) then
    for _, name in ipairs(fs.list(RELEASES)) do
      if not name:find("%.tmp$") and usable(name) then return { active = name } end
    end
  end
  return nil
end

local screen = term.current()

local function say(color, text)
  if term.isColor() then term.setTextColor(color) end
  print(text)
  if term.isColor() then term.setTextColor(colors.white) end
end

local state = loadState()
if not state then
  say(colors.red, "BaseOS: no usable release found. Run the installer again.")
  return
end

-- Give up on the active release and return to the previous one.
local function fallBack(code, reason)
  state.failed = {
    version = state.active, code = code, reason = tostring(reason), at = os.epoch("utc"),
  }
  state.active, state.previous = state.previous, nil
  state.trial, state.tries, state.crashes, state.lastError = nil, nil, nil, nil
  saveState(state)
  os.reboot()
end

if state.trial then
  if (state.tries or 0) >= MAX_TRIES and usable(state.previous) then
    fallBack(state.lastCode or "crash", state.lastError or "restarted repeatedly during its trial")
  end
  state.tries = (state.tries or 0) + 1
  saveState(state)
end

local uptime, lastAlive = 0, 0
local pendingReason
-- Set once this session is about to restart. From then on `state` describes the next
-- session, so nothing that still happens in this one may be blamed on it.
local leaving = false

local ctx = {
  loader = LOADER_VERSION,
  version = state.active,
  previous = state.previous,
  trial = state.trial == true,
  failed = state.failed,
  base = BASE,
  releases = RELEASES,
  root = fs.combine(RELEASES, state.active),
}

function ctx.alive() lastAlive = uptime end

-- Explains why the release has not confirmed yet; used if the trial runs out.
function ctx.note(reason) pendingReason = reason end

function ctx.confirm()
  if not state.trial then return end
  state.trial, state.tries, state.lastError, state.lastCode = nil, nil, nil, nil
  state.failed = nil
  ctx.trial, ctx.failed = false, nil
  saveState(state)
end

-- Record that a release could not be installed, so the server hears about it.
function ctx.reportFailure(version, code, reason)
  state.failed = { version = version, code = code, reason = tostring(reason), at = os.epoch("utc") }
  ctx.failed = state.failed
  saveState(state)
end

function ctx.activate(version)
  assert(usable(version), "release is not installed: " .. tostring(version))
  if version == state.active then return end
  state.previous, state.active = state.active, version
  state.trial, state.tries, state.crashes = true, 0, nil
  state.lastError, state.lastCode, state.failed = nil, nil, nil
  leaving = true
  saveState(state)
  os.reboot()
  while true do coroutine.yield() end
end

local function runRelease()
  local env = setmetatable({ shell = shell, multishell = multishell }, { __index = _G })
  env.require, env.package = require("cc.require").make(env, ctx.root)
  local main, err = loadfile(fs.combine(ctx.root, "main.lua"), nil, env)
  if not main then error(err, 0) end
  main(ctx)
  error("the program ended unexpectedly", 0)
end

-- Counts timer ticks instead of real time, so server lag cannot cause a false alarm.
local function watchdog()
  while true do
    local timer = os.startTimer(1)
    repeat local event, id = os.pullEventRaw() until event == "timer" and id == timer
    uptime = uptime + 1
    if leaving then
      -- wait for the restart
    elseif state.trial and uptime >= CONFIRM_SECS then
      return "unconfirmed", pendingReason or "did not report healthy in time"
    elseif uptime - lastAlive >= HANG_SECS then
      return "hung", "stopped responding"
    elseif not state.trial and state.crashes and uptime >= STABLE_SECS then
      state.crashes = nil
      saveState(state)
    end
  end
end

local code, reason
local ok, err = pcall(parallel.waitForAny, runRelease, function() code, reason = watchdog() end)
if not ok then code, reason = "crash", err end

if leaving then os.reboot() end

if tostring(reason) == "Terminated" then
  if state.trial then state.tries = state.tries - 1 saveState(state) end
  say(colors.yellow, "BaseOS stopped. Type 'reboot' to start it again.")
  return
end

term.redirect(screen)
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
say(colors.red, "BaseOS problem: " .. tostring(reason))

if state.trial then
  state.lastCode, state.lastError = code, tostring(reason)
  saveState(state)
  if code ~= "crash" and usable(state.previous) then fallBack(code, reason) end
else
  state.crashes = (state.crashes or 0) + 1
  saveState(state)
  if state.crashes >= MAX_CRASHES and usable(state.previous) then fallBack(code, reason) end
end

local wait = math.min(RETRY_SECS * 2 ^ ((state.crashes or 1) - 1), 60)
print("Restarting in " .. wait .. " seconds...")
sleep(wait)
os.reboot()
