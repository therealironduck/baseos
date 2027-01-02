-- The main server: hands out releases, runs rollouts and shows the console.
local auth = require("lib.auth")
local config = require("config")
local files = require("lib.files")
local github = require("lib.github")
local net = require("lib.net")
local releases = require("lib.releases")
local sha1 = require("lib.sha1")
local ui = require("lib.ui")
local Access = require("server.access")
local Console = require("server.console")
local Health = require("server.health")
local overview = require("server.overview")
local Pages = require("server.pages")
local Relay = require("server.relay")
local Rollout = require("server.rollout")
local Stock = require("server.stock")
local Viewer = require("lib.viewer")

local CHUNK = 16 * 1024
local MAX_STRANGERS = 50
local HELP = "update, rollback, pair <id> <code>, forget <id>, timeout <id> <seconds>, approve <id>, retry <id>"

return function(ctx, device)
  net.port = device.port or net.DEFAULT_PORT
  local dataDir = fs.combine(ctx.base, "data")
  local devicesFile = fs.combine(dataDir, "devices.tbl")
  local rolloutFile = fs.combine(dataDir, "rollout.tbl")
  local keysFile = fs.combine(dataDir, "keys.tbl")
  local logFile = fs.combine(dataDir, "server.log")
  local lines, jobs = {}, {}
  local busy, modems, heardDevice = nil, 0, false
  local lastSave = 0

  local function log(level, text)
    lines[#lines + 1] = { level = level, text = text }
    if #lines > 50 then table.remove(lines, 1) end
    pcall(function()
      if fs.exists(logFile) and fs.getSize(logFile) > 20000 then
        fs.delete(logFile .. ".old")
        fs.move(logFile, logFile .. ".old")
      end
      if not fs.exists(dataDir) then fs.makeDir(dataDir) end
      local file = fs.open(logFile, "a")
      file.writeLine(os.date("!%Y-%m-%d %H:%M:%S ") .. level:upper() .. " " .. text)
      file.close()
    end)
    os.queueEvent("baseos_status")
  end

  -- Show what happened before the last restart, for example why an update failed.
  for line in (files.read(logFile) or ""):gmatch("[^\r\n]+") do
    local level, text = line:match("^%S+ %S+ (%u+) (.*)$")
    if level then
      lines[#lines + 1] = { level = level:lower(), text = text }
      if #lines > 50 then table.remove(lines, 1) end
    end
  end

  local rollout = Rollout.new({
    now = function() return os.epoch("utc") end,
    config = config, log = log, version = ctx.version,
    devices = files.loadTable(devicesFile), state = files.loadTable(rolloutFile),
  })

  local deviceKeys = files.loadTable(keysFile) or {}
  for id, key in pairs(deviceKeys) do net.setKey(id, key) end
  -- Devices without a key cannot report, so a rollout must not wait for them.
  for id, entry in pairs(rollout.devices) do
    if not deviceKeys[id] then entry.seen, rollout.state.inflight[id] = nil, nil end
  end

  local health = Health.new({
    now = rollout.now, config = config, log = log, rollout = rollout,
    isPaired = function(id) return deviceKeys[id] ~= nil end,
  })

  local stock = Stock.new({
    path = fs.combine(dataDir, "stock.tbl"), now = rollout.now, devices = rollout.devices, keys = deviceKeys,
  })

  local access = Access.new({ path = fs.combine(dataDir, "access.tbl"), now = rollout.now, log = log })
  local pages = Pages.new({ access = access, devices = rollout.devices, now = rollout.now })

  local function sendTo(id, message) if deviceKeys[id] then net.toDevice(id, message) end end
  local viewer = Viewer.new({
    now = rollout.now, send = sendTo,
    name = function(id) return rollout:name(id) end,
    silent = function(id)
      local entry = rollout.devices[id]
      return entry and rollout:isOnline(entry) and "Does not answer. It may need an update" or "Not reachable"
    end,
    extra = function(id) return pages:deviceFields(id) end,
  })
  local relay = Relay.new({ now = rollout.now, send = sendTo, devices = rollout.devices, access = access })

  -- Computers that sent something without a valid signature. Kept apart from the registry
  -- and only for a short time, because anybody can send such messages.
  local strangers, strangerCount = {}, 0

  local function meet(id, body)
    if not strangers[id] then
      if strangerCount >= MAX_STRANGERS then return end
      strangerCount = strangerCount + 1
    end
    local function text(value) return type(value) == "string" and value:gsub("%c", " "):sub(1, 30) or nil end
    strangers[id] = {
      label = text(body.label), program = text(body.program), version = text(body.version),
      proof = body.proof, seen = rollout.now(),
    }
  end

  local function dismiss(id)
    if strangers[id] then strangers[id], strangerCount = nil, strangerCount - 1 end
  end

  local function forgetStrangers()
    local old = {}
    for id, entry in pairs(strangers) do
      if not rollout:isOnline(entry) then old[#old + 1] = id end
    end
    for _, id in ipairs(old) do dismiss(id) end
  end

  local function setKey(id, key)
    deviceKeys[id] = key
    files.saveTable(keysFile, deviceKeys)
    net.setKey(id, key)
  end

  local function save(force)
    if not (rollout.dirty or force) then return end
    rollout.dirty = false
    files.saveTable(rolloutFile, rollout.state)
    files.saveTable(devicesFile, rollout.devices)
    lastSave = os.epoch("utc")
  end

  -- What a device says about itself, for the lists. Problems go to the log once.
  local function noteState(id, state)
    local entry = rollout.devices[id]
    local clean = {}
    for _, name in ipairs({ "text", "color", "reason", "alert" }) do
      local value = type(state) == "table" and state[name]
      if type(value) == "string" then clean[name] = value:gsub("%c", " "):sub(1, 200) end
    end
    entry.state = clean
    local farm = type(state) == "table" and state.farm == true or nil
    if entry.farm ~= farm then entry.farm, rollout.dirty = farm, true end
    if entry.alert ~= clean.alert then
      if clean.alert then log("alert", rollout:name(id) .. ": " .. clean.alert)
      else log("info", rollout:name(id) .. " works again") end
      entry.alert, rollout.dirty = clean.alert, true
    end
  end

  -- Requests from devices -------------------------------------------------

  local handlers = {}

  local function identity()
    return { id = os.getComputerID(), name = device.label, port = net.port }
  end

  -- Somebody is looking for servers, see lib/servers.lua.
  function handlers.ping() return identity() end

  -- `trust` comes from net.decode, `paired` tells whether both sides have the same key.
  -- Only signed messages count. A correct proof is not enough, it could be a recording.
  function handlers.hello(id, body, trust, paired)
    -- A new server release must understand signatures, unless there are none yet.
    if trust == "signed" or next(deviceKeys) == nil then heardDevice = true end
    if trust ~= "signed" then
      if paired then return { paired = true } end
      meet(id, body)
      -- Releases from before signing cannot show a code. They get the current version
      -- without being registered. Newer releases ignore an unsigned offer.
      local state, failed = rollout.state, body.failed
      local offer = body.proof == nil and state.phase == "idle" and not ctx.trial and not body.trial
        and body.updates ~= "manual" and body.version ~= state.target
        and not (type(failed) == "table" and failed.version == state.target)
      return { paired = false, update = offer and state.target or nil }
    end
    dismiss(id)
    local update = rollout:hello(id, body)
    noteState(id, body.state)
    if ctx.trial then update = nil end
    save()
    os.queueEvent("baseos_status")
    return {
      update = update, paired = true, server = identity(),
      stock = type(body.stock) == "string" and stock:offer(id, body.stock) or nil,
    }
  end

  function handlers.manifest(_, body)
    local version = body.version or rollout.state.target
    local manifest = type(version) == "string" and version:match("^%x+$")
      and releases.manifest(ctx.releases, version)
    if not manifest then error("the server does not have this version", 0) end
    return manifest
  end

  -- The description of a device whose settings are open, see lib/panel.lua.
  function handlers.panel(id, body, trust)
    if trust ~= "signed" then return end
    viewer.remote:receive(id, body)
    relay:receive(id, body)
    os.queueEvent("baseos_status")
  end

  -- Pocket computers: the state of the base, and commands for a farm.
  function handlers.overview(id, _, trust)
    if trust ~= "signed" then error("not paired", 0) end
    relay:check(id)
    local player = access:owner(id)
    return {
      farms = overview.farms(rollout), status = overview.status(rollout),
      player = player and player.name, needsPlayer = access:isActive() and not player,
    }
  end

  function handlers.relay(id, body, trust)
    if trust == "signed" then relay:command(id, body) end
  end

  local cachedKey, cachedData
  function handlers.file(id, body, trust)
    if trust == "signed" then rollout:touch(id) end
    local manifest = handlers.manifest(id, body)
    if not manifest.files[body.path] then error("unknown file", 0) end
    local key = manifest.version .. "/" .. body.path
    if cachedKey ~= key then
      cachedKey, cachedData = key, files.read(fs.combine(ctx.releases, key))
    end
    if not cachedData then cachedKey = nil error("file is missing on the server", 0) end
    local offset = tonumber(body.offset) or 0
    return { data = cachedData:sub(offset + 1, offset + CHUNK) }
  end

  local function network()
    while true do
      local _, _, channel, _, raw = os.pullEvent("modem_message")
      local message, trust
      if channel == net.port or channel == net.DISCOVERY then message, trust = net.fromDevice(raw) end
      if channel == net.DISCOVERY and message and message.t ~= "ping" then message = nil end
      local handler = message and handlers[message.t]
      if handler and type(message.body) == "table" then
        local id = message.from
        -- Right after pairing, a device waits for a signed answer before it uses its new key.
        local paired = trust == "signed"
          or deviceKeys[id] ~= nil and message.body.proof == auth.proof(deviceKeys[id], id)
        local ok, result = pcall(handler, id, message.body, trust, paired)
        -- Messages without an ID expect no answer.
        if message.id then
          net.toDevice(id, {
            t = "reply", id = message.id,
            body = ok and result or nil, err = not ok and tostring(result) or nil,
          }, not paired)
        end
      end
    end
  end

  -- The server's own version ----------------------------------------------

  -- Like every device, a new server release must prove it can receive updates.
  local function checkSelf()
    if modems == 0 then return "no modem attached" end
    if rollout.state.phase ~= "revert" then
      local manifest = releases.manifest(ctx.releases, ctx.version)
      local ok, data = pcall(github.file, ctx.version, "main.lua")
      if not ok then return data end
      if sha1.gitBlob(data) ~= manifest.files["main.lua"].sha then return "GitHub check failed" end
      local found, err = pcall(github.latest)
      if not found and not tostring(err):find("limit", 1, true) then return err end
    end
    if rollout.state.expectDevices and not heardDevice then return "no device can reach the server" end
  end

  local function maintain()
    while ctx.trial do
      local problem = checkSelf()
      if problem then ctx.note(problem) sleep(3) else ctx.confirm() end
    end
    if ctx.failed then rollout:serverFailed(ctx.failed.version, ctx.failed.reason) end
    rollout:serverReady(ctx.version)
    save()
    while true do
      local target = rollout.state.target
      local gaveUp = ctx.failed and ctx.failed.version == target
      if target ~= ctx.version and not gaveUp then
        save(true)
        if releases.isIntact(ctx.releases, target) then ctx.activate(target) end
        log("alert", "Release " .. target:sub(1, 7) .. " is damaged on the server")
        rollout:serverFailed(target, "release is damaged")
        ctx.reportFailure(target, "download", "release is damaged")
      end
      rollout:tick()
      health:tick()
      forgetStrangers()
      save(os.epoch("utc") - lastSave > 60000)
      sleep(1)
    end
  end

  -- Commands --------------------------------------------------------------

  local function pokeDevices()
    for id in pairs(rollout.devices) do net.toDevice(id, { t = "poke" }) end
  end

  local commands = {}

  function commands.update(option)
    busy = "Checking GitHub"
    local version = github.latest()
    local state = rollout.state
    if version == state.target then return "Already up to date (" .. version:sub(1, 7) .. ")" end
    if state.phase ~= "idle" then error("an update is already running", 0) end
    if state.bad[version] and option ~= "force" then
      local _, reason = rollout:start(version)
      error(reason, 0)
    end
    local manifest = github.manifest(version)
    local current = releases.manifest(ctx.releases, state.target)
    if option ~= "force" and current and releases.sameFiles(manifest, current) then
      return "Already up to date, " .. version:sub(1, 7) .. " changes nothing for the computers"
    end
    busy = "Downloading " .. version:sub(1, 7)
    releases.prune(ctx.releases, { ctx.version, state.target, state.previous })
    releases.install(ctx.releases, manifest, function(path)
      ctx.alive()
      local data = github.file(version, path)
      -- Catch typing mistakes before any computer runs the release.
      if path:find("%.lua$") then
        local ok, err = load(data, "=" .. path)
        if not ok then error("release rejected, " .. err, 0) end
      end
      return data
    end, ctx.version)
    local ok, err = rollout:start(version, option == "force")
    if not ok then error(err, 0) end
    ctx.failed = nil -- an earlier failure must not block a forced second attempt
  end

  function commands.rollback()
    local ok, err = rollout:rollback()
    if not ok then error(err, 0) end
    pokeDevices()
  end

  function commands.approve(id)
    local ok, err = rollout:approve(tonumber(id))
    if not ok then error(err, 0) end
    pokeDevices()
    return "Approved"
  end

  function commands.retry(id)
    local ok, err = rollout:retry(tonumber(id))
    if not ok then error(err, 0) end
    pokeDevices()
    return "Will try again"
  end

  function commands.pair(id, ...)
    id = tonumber(id)
    local code = auth.parseCode(table.concat({ ... }))
    if not id or not code then error("Usage: pair <id> <code>, as shown on the device", 0) end
    local stranger = strangers[id]
    if not stranger or not stranger.proof then error("Computer #" .. id .. " is not waiting to be paired. If it shows a code, try again in a few seconds", 0) end
    local key = auth.deriveKey(id, code)
    if auth.proof(key, id) ~= stranger.proof then
      error("Wrong code. Compare it with the screen of computer #" .. id, 0)
    end
    setKey(id, key)
    dismiss(id)
    net.toDevice(id, { t = "poke" })
    local hint = stranger.program == "pocket" and access:isActive() and ". Choose its player in ACCESS" or ""
    return (stranger.label or "Computer") .. " (#" .. id .. ") is paired" .. hint
  end

  function commands.forget(id)
    id = tonumber(id)
    local name = id and rollout:name(id)
    if not id or not (rollout:forget(id) or deviceKeys[id] or strangers[id]) then error("unknown device", 0) end
    setKey(id, nil)
    dismiss(id)
    stock:renew()
    access:forget(id)
    return "Forgot " .. name
  end

  function commands.timeout(id, seconds)
    local entry = rollout.devices[tonumber(id)]
    if not entry then error("unknown device", 0) end
    local value = tonumber(seconds)
    if seconds ~= "default" and not (value and value >= 0) then
      error("Usage: timeout <id> <seconds>, 0 for no alerts, or 'default'", 0)
    end
    entry.timeout = value
    rollout.dirty = true
    local limit = health:limit(entry)
    return rollout:name(tonumber(id)) .. (limit == 0 and " raises no alert when it is missing"
      or " counts as missing after " .. limit .. " s")
  end

  function commands.help() return HELP end

  local function work()
    while true do
      while #jobs == 0 do os.pullEvent("baseos_job") end
      local words = {}
      for word in table.remove(jobs, 1):gmatch("%S+") do words[#words + 1] = word end
      local command = commands[(words[1] or ""):lower()]
      if command then
        local ok, result = pcall(command, table.unpack(words, 2))
        busy = nil
        if result == "Terminated" then error(result, 0) end
        if result then log(ok and "info" or "alert", tostring(result)) end
        save()
      elseif words[1] then
        log("info", "Unknown command. Try: " .. HELP)
      end
      os.queueEvent("baseos_status")
    end
  end

  local function listen()
    net.open(net.DISCOVERY)
    return net.open(net.port)
  end

  -- When a rollout moves on, wake the devices instead of waiting for their next report.
  local function wake()
    local last
    while true do
      local phase = rollout.state.phase
      if phase ~= last and not ctx.trial and phase ~= "server" and phase ~= "idle" then pokeDevices() end
      last = phase
      modems = listen()
      ctx.alive()
      sleep(1)
    end
  end

  local console = {
    rollout = rollout, viewer = viewer, pages = pages, access = access, lines = lines,
    wrongPassword = function() log("alert", "Wrong admin password") end,
    status = function() return { name = device.label, port = net.port, version = ctx.version, trial = ctx.trial, busy = busy, modems = modems } end,
    strangers = function()
      local found = {}
      for id, entry in pairs(strangers) do if not deviceKeys[id] then found[id] = entry end end
      return found
    end,
    submit = function(text)
      jobs[#jobs + 1] = text
      os.queueEvent("baseos_job")
    end,
  }

  ui.setup()
  log("info", "Server started. Type 'help' for all commands")
  modems = listen()
  parallel.waitForAny(network, maintain, work, wake, function() Console.run(console) end)
end
