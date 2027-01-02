-- Base of all farm programs: both switches, redstone outputs and the state to show.
-- A farm runs only if it is switched on by a player and wanted by its rules.
--
-- A program is only a list of settings. A setting of the kind `output` becomes several
-- ones: where the signal goes, whether it is inverted, and whether it pulses.
local App = require("lib.app")
local outputs = require("lib.outputs")

local CHECK_SECS = 5 -- a relay may have been replaced, so outputs are set again this often

local function expand(field)
  local id = field.id
  local function isSet(app) return app:get(id) ~= "" end
  local function pulses(app) return isSet(app) and app:get(id .. "_mode") == "pulse" end
  return {
    { id = id, kind = "choice", label = field.label, default = "", options = outputs.options },
    { id = id .. "_inverted", kind = "switch", label = "Inverted", default = false, visible = isSet },
    { id = id .. "_mode", kind = "choice", label = "Signal", default = "steady", visible = isSet,
      options = { { "steady", "steady" }, { "pulse", "pulses" } } },
    { id = id .. "_on", kind = "number", label = "Pulse on for", default = 1, min = 0.1, max = 86400, unit = "s", visible = pulses },
    { id = id .. "_off", kind = "number", label = "Pulse off for", default = 10, min = 0.1, max = 86400, unit = "s", visible = pulses },
  }
end

return function(program)
  local settings, signals = {}, {}
  for _, field in ipairs(program.settings) do
    if field.kind == "output" then
      signals[#signals + 1] = { id = field.id, label = field.label, pulse = {} }
      for _, part in ipairs(expand(field)) do settings[#settings + 1] = part end
    else
      settings[#settings + 1] = field
    end
  end

  return function(ctx, device)
    local app
    local problem -- why an output cannot be controlled

    -- Rules come with the AE2 stock. Without one, a farm is always wanted.
    local function wanted() return true end

    local function missingOutput()
      for _, signal in ipairs(signals) do if app:get(signal.id) == "" then return signal.label end end
    end

    local function status()
      local missing = missingOutput()
      if problem then return { text = "ERROR", color = "bad", reason = problem, alert = problem } end
      if missing then return { text = "SETUP", color = "warn", reason = missing .. " is not set" } end
      if not app:get("enabled") then return { text = "OFF", color = "dim", reason = "Switched off" } end
      local yes, reason = wanted()
      if not yes then return { text = "WAITING", color = "accent", reason = reason } end
      return { text = "RUNNING", color = "good", reason = reason or "Always runs while switched on" }
    end

    -- Sets one output. Returns the seconds until it changes by itself.
    local function drive(signal, running)
      local output, now = app:get(signal.id), os.epoch("utc")
      if signal.output and signal.output ~= output then outputs.write(signal.output, false) end
      signal.output = output ~= "" and output or nil
      if not signal.output then return end
      local on, wait = running, nil
      if running and app:get(signal.id .. "_mode") == "pulse" then
        on = outputs.pulse(signal.pulse, now, app:get(signal.id .. "_on"), app:get(signal.id .. "_off"))
        wait = (signal.pulse.at - now) / 1000
      else
        signal.pulse = {}
      end
      local ok, err = outputs.write(output, on ~= app:get(signal.id .. "_inverted"))
      if not ok then problem = err end
      return wait
    end

    local function control()
      while true do
        local before, pause = problem, CHECK_SECS
        problem = nil
        local running = app:get("enabled") and not missingOutput() and wanted()
        for _, signal in ipairs(signals) do pause = math.min(pause, drive(signal, running) or pause) end
        if problem ~= before then os.queueEvent("baseos_status") end
        local timer = os.startTimer(math.max(0.05, pause))
        repeat
          local event, a = os.pullEvent()
        until event == "timer" and a == timer or event == "baseos_control"
          or event == "peripheral" or event == "peripheral_detach"
        os.cancelTimer(timer)
      end
    end

    app = App.new(ctx, device, {
      fields = settings, status = status,
      changed = function(id)
        -- New timing applies at once instead of after the current pulse.
        for _, signal in ipairs(signals) do if id:find(signal.id .. "_", 1, true) == 1 then signal.pulse = {} end end
        os.queueEvent("baseos_control")
      end,
    })
    parallel.waitForAny(control, app:tasks())
  end
end
