-- Keeps a device connected to the server: reports its state and installs updates
-- while the device's own program keeps running.
local config = require("config")
local net = require("lib.net")
local pairing = require("lib.pairing")
local releases = require("lib.releases")
local sha1 = require("lib.sha1")
local M = {}

function M.fetchFile(version, path, info, onProgress)
  local parts, received = {}, 0
  repeat
    local part, err = net.request("file", { version = version, path = path, offset = received }, 4, 6)
    if not part then error(err, 0) end
    if type(part.data) ~= "string" or (part.data == "" and info.size > 0) then
      error("server sent an invalid file: " .. path, 0)
    end
    parts[#parts + 1] = part.data
    received = received + #part.data
    if onProgress then onProgress() end
  until received >= info.size
  return table.concat(parts)
end

function M.fetchManifest(version)
  local manifest, err = net.request("manifest", { version = version }, 4, 5)
  if not manifest then error(err, 0) end
  return releases.checkManifest(manifest)
end

-- A new release has to prove that it could receive the next update. Otherwise a
-- broken updater would strand the device.
local function selfTest(ctx)
  local manifest = M.fetchManifest(ctx.version)
  local info = manifest.files["main.lua"]
  local data = M.fetchFile(ctx.version, "main.lua", info, ctx.alive)
  if sha1.gitBlob(data) ~= info.sha then error("self-test received a damaged file", 0) end
end

local function update(ctx, version, status)
  status.activity = "Updating to " .. version:sub(1, 7)
  os.queueEvent("baseos_status")
  local ok, err = pcall(function()
    if not releases.isIntact(ctx.releases, version) then
      releases.prune(ctx.releases, { ctx.version })
      local manifest = M.fetchManifest(version)
      if manifest.version ~= version then error("server sent the wrong version", 0) end
      releases.install(ctx.releases, manifest, function(path, info)
        return M.fetchFile(version, path, info, ctx.alive)
      end, ctx.version)
    end
  end)
  if ok then ctx.activate(version) end
  if err == "Terminated" then error(err, 0) end
  local code = err == "server does not answer" and "no_contact" or "download"
  ctx.reportFailure(version, code, err)
  status.activity = nil
end

-- `status.changed` is set when there is news, possibly while the last report was still
-- being sent.
local function waitForNextReport(seconds, status)
  if status.changed and status.connected then return end
  local timer = os.startTimer(seconds)
  local own = net.channel(os.getComputerID())
  while true do
    local event, a, channel, _, raw = os.pullEvent()
    if event == "timer" and a == timer then return end
    if event == "baseos_report" and status.connected then os.cancelTimer(timer) return end
    if event == "modem_message" and channel == own then
      local message = net.fromServer(raw)
      if message and message.t == "poke" then os.cancelTimer(timer) return end
    end
  end
end

function M.run(ctx, device, status)
  pairing.load(ctx.base)
  while true do
    ctx.alive()
    local pause = config.hello_secs * (0.8 + math.random() * 0.4)
    status.changed = false
    local answer, err, trust = net.request("hello", {
      program = device.program, label = device.label, updates = device.updates,
      version = ctx.version, trial = ctx.trial, failed = ctx.failed, loader = ctx.loader,
      proof = pairing.proof(), state = status.summary and status.summary(),
    }, 4, 1)
    status.connected, status.problem = answer ~= nil, err
    if answer and answer.paired == false then
      -- The server can only check a code after hearing its proof, so show it after that.
      if pairing.proof() then status.code = pairing.code() else pairing.needCode() pause = 0 end
    elseif answer then
      status.code = nil
    end
    if ctx.trial then
      pause = 2
      if answer and answer.paired == false and net.hasKey("server") then
        -- Either the server forgot this device, or this release signs incorrectly.
        ctx.note("the server does not accept the key of this device")
      elseif answer then
        local ok, why = pcall(selfTest, ctx)
        if ok then
          ctx.confirm()
          releases.prune(ctx.releases, { ctx.version, ctx.previous })
          pause = 0
        elseif why == "Terminated" then
          error(why, 0)
        else
          ctx.note(why)
        end
      else
        ctx.note(err)
      end
    elseif answer and trust == "signed" and type(answer.update) == "string" then
      update(ctx, answer.update, status)
      pause = 1
    end
    os.queueEvent("baseos_status")
    waitForNextReport(pause, status)
  end
end

return M
