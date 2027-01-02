-- Base of all farm programs: both switches, redstone outputs and the state to show.
-- A farm runs only if it is switched on by a player and wanted by its rules.
--
-- A program is only a list of settings. A setting of the kind `output` becomes several
-- ones: where the signal goes, whether it is inverted, and whether it pulses.
local App = require("lib.app")
local fields = require("lib.fields")
local files = require("lib.files")
local group = require("lib.group")
local outputs = require("lib.outputs")
local rules = require("lib.rules")
local Stock = require("lib.stock")
local Throughput = require("lib.throughput")

local CHECK_SECS = 5 -- a relay may have been replaced, so outputs are set again this often
local MEASURE_SECS = 5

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
    local app, settings = nil, { table.unpack(settings) }
    local problem -- why an output cannot be controlled

    -- Which items are low survives a restart, so the farm continues the way it was.
    local lowFile = fs.combine(ctx.base, "data", "low.tbl")
    local low = files.loadTable(lowFile) or {}
    local decision = { wanted = false }
    local rate, measured, missingChest

    local stock = Stock.new(function(amount)
      if measured == "" then rate:add(os.epoch("utc"), amount) end
    end)

    -- Applies the rules to the current stock.
    local function decide()
      local list, needed, before = app:get("rules"), {}, {}
      for _, rule in ipairs(list) do if rule.type == "stock" then needed[#needed + 1] = rule.item end end
      stock:need(needed)
      for item in pairs(low) do before[item] = true end
      local wanted, reason, alert = rules.evaluate(list, {
        all = #list > 1 and app:get("combine") == "all", unknown = app:get("unknown") or rules.STOP, low = low,
        read = function(item) return stock:read(item) end,
      })
      local isNeeded, changed = {}, false
      for _, item in ipairs(needed) do isNeeded[item] = true end
      for item in pairs(before) do
        if not isNeeded[item] then low[item] = nil end
        changed = changed or not low[item]
      end
      for item in pairs(low) do changed = changed or not before[item] end
      if changed then pcall(files.saveTable, lowFile, low) end
      if decision.wanted ~= wanted or decision.reason ~= reason or decision.alert ~= alert then
        decision = { wanted = wanted, reason = reason, alert = alert }
        os.queueEvent("baseos_status")
      end
    end

    -- Returns the text for a monitor, and a line for the settings screen.
    local function production()
      if not rate or measured == "" and #app:get("rules") == 0 then return nil end
      if missingChest then return nil, { "Produced", "chest is missing", "warn" } end
      local text = fields.amount(rate:perHour(os.epoch("utc"))) .. " / h"
      if measured == "" then return "AE2 +" .. text, { "AE2 stock", "+" .. text } end
      return text, { "Produced", text }
    end

    -- Counts what the farm produces.
    local function measure()
      local last, shown
      while true do
        local now, source = os.epoch("utc"), app:get("measure")
        if source ~= measured then measured, rate, last = source, Throughput.new(now), nil end
        missingChest = nil
        if source ~= "" then
          local count = Throughput.count(source)
          if count and last and count > last then rate:add(now, count - last) end
          last, missingChest = count, not count
        end
        local _, row = production()
        local text = row and row[2]
        if text ~= shown then shown = text os.queueEvent("baseos_status") end
        local timer = os.startTimer(MEASURE_SECS)
        repeat
          local event, a = os.pullEvent()
        until event == "timer" and a == timer or event == "baseos_measure"
        os.cancelTimer(timer)
      end
    end

    local function missingOutput()
      for _, signal in ipairs(signals) do if app:get(signal.id) == "" then return signal.label end end
    end

    local function status()
      local missing, produced = missingOutput(), (production())
      if problem then return { text = "ERROR", color = "bad", reason = problem, alert = problem } end
      if missing then return { text = "SETUP", color = "warn", reason = missing .. " is not set" } end
      if not app:get("enabled") then return { text = "OFF", color = "dim", reason = "Switched off" } end
      local alert = decision.alert
      return {
        text = decision.wanted and "RUNNING" or "WAITING", reason = decision.reason, rate = produced,
        color = alert and "warn" or decision.wanted and "good" or "accent", alert = alert,
      }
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
        decide()
        local running = app:get("enabled") and not missingOutput() and decision.wanted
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

    settings[#settings + 1] = rules.settings(stock)
    settings[#settings + 1] = { id = "other_title", kind = "heading", title = true, label = "GENERAL" }
    settings[#settings + 1] = { id = "measure", kind = "choice", label = "Measure", default = "", options = Throughput.options }
    group.load(ctx.base)
    app = App.new(ctx, device, {
      fields = settings, status = status, stock = true,
      info = function()
        local _, row = production()
        return { row }
      end,
      changed = function(id)
        -- New timing applies at once instead of after the current pulse.
        for _, signal in ipairs(signals) do if id:find(signal.id .. "_", 1, true) == 1 then signal.pulse = {} end end
        os.queueEvent("baseos_control")
        if id == "measure" then os.queueEvent("baseos_measure") end
      end,
    })
    if not app.values.rules then app.values.rules = {} end
    parallel.waitForAny(control, measure, function() stock:run() end, app:tasks())
  end
end
