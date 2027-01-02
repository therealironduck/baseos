-- Screen of the server: lists of devices and farms, the settings of a device, the log and
-- a command line. `server` gives access to what it shows:
--   rollout, remote, lines, isPaired(id), strangers() and status(), submit(text)
local strings = require("cc.strings")
local Panel = require("lib.panel")
local ui = require("lib.ui")
local M = {}

local LOG_ROWS = 5
-- Devices that need attention come first.
local RANK = { failed = 1, missing = 2, ["approve?"] = 3, unpaired = 4, error = 5, testing = 6, outdated = 7, offline = 8, ok = 9 }

function M.run(server)
  local rollout, remote = server.rollout, server.remote
  local input, previous = "", ""
  local tab, views = "devices", { devices = {}, farms = {} }
  local areas, panel = {}, nil

  local function close()
    remote:close()
    panel = nil
  end

  local function open(id)
    remote:open(id)
    panel = Panel.new(function(key, value) return remote:set(key, value) end)
  end

  -- Lists -----------------------------------------------------------------

  local function deviceRows(strangers)
    local ids, entries, rows = {}, {}, {}
    for id, entry in pairs(rollout.devices) do entries[id] = entry end
    for id, entry in pairs(strangers) do entries[id] = entry end
    for id in pairs(entries) do ids[#ids + 1] = id end
    local function describe(id)
      if entries[id] == strangers[id] then return "unpaired", "warn" end
      local status, color = rollout:describe(entries[id])
      if status == "ok" and entries[id].state and entries[id].state.alert then return "error", "bad" end
      return status, color
    end
    table.sort(ids, function(a, b)
      local ra = RANK[describe(a)]
      local rb = RANK[describe(b)]
      if ra ~= rb then return ra < rb end
      return a < b
    end)
    for _, id in ipairs(ids) do
      rows[#rows + 1] = {
        action = entries[id] ~= strangers[id] and function() open(id) end or nil,
        draw = function(x, y, width)
          local entry = entries[id]
          local status, color = describe(id)
          ui.text(x, y, (" %-4d %s"):format(id, entry.label or entry.program or "?"), nil, nil, width - 18)
          ui.text(x + width - 18, y, (entry.version or "?"):sub(1, 7), ui.color.dim, nil, 9)
          ui.text(x + width - 9, y, status, ui.color[color], nil, 9)
        end,
      }
    end
    return rows
  end

  -- What a farm last said about itself, unless it is gone.
  local function farmState(device)
    local status, color = rollout:describe(device)
    if device.missing then return 1, "MISSING", color, "Not reachable" end
    if not rollout:isOnline(device) then return 2, status:upper(), "warn", "Not reachable" end
    local state = device.state or {}
    return state.alert and 1 or 3, state.text or "?", state.color or "dim", state.reason or ""
  end

  local function farmRows()
    local farms, rows, problems = {}, {}, false
    for id, device in pairs(rollout.devices) do
      if device.farm then
        local rank, text, color, reason = farmState(device)
        problems = problems or rank == 1
        farms[#farms + 1] = { id = id, name = device.label or "?", rank = rank, text = text, color = color, reason = reason }
      end
    end
    table.sort(farms, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
      return a.id < b.id
    end)
    for _, farm in ipairs(farms) do
      rows[#rows + 1] = {
        action = function() open(farm.id) end,
        draw = function(x, y, width)
          local name = math.floor(width * 0.4)
          ui.text(x, y, " " .. farm.name, nil, nil, name)
          ui.text(x + name, y, " " .. farm.text, ui.color[farm.color], nil, 9)
          ui.text(x + name + 9, y, " " .. farm.reason, ui.color.dim, nil, width - name - 9)
        end,
      }
    end
    if #rows == 0 then
      rows[1] = { draw = function(x, y, width)
        ui.text(x, y, " No farms yet. Run the installer and choose 'farm'", ui.color.dim, nil, width)
      end }
    end
    return rows, problems
  end

  local function drawLists(width, height, status)
    local state = rollout.state
    ui.header(status.name or "BASEOS SERVER", "port " .. status.port .. "  " .. status.version:sub(1, 7) .. (status.trial and " testing" or ""))
    local activity = status.busy or (state.phase ~= "idle" and "Rollout: " .. state.phase) or "All systems ready"
    local problem = status.modems == 0
    if problem then activity = "No modem attached" end
    if state.problem and not status.busy and state.phase == "idle" and not problem then
      activity, problem = state.problem, true
    end
    ui.text(1, 2, " " .. activity, problem and ui.color.bad or ui.color.accent, nil, width)

    local strangers, unpaired, total = server.strangers(), 0, 0
    for _ in pairs(strangers) do unpaired = unpaired + 1 end
    for _ in pairs(rollout.devices) do total = total + 1 end
    local farms, farmProblems = farmRows()
    ui.text(1, 3, "", nil, nil, width)
    local x = 1
    for _, name in ipairs({ "devices", "farms" }) do
      local active = name == tab
      local color = active and ui.color.background or name == "farms" and farmProblems and ui.color.bad or ui.color.accent
      ui.button(areas, x, 3, " " .. name:upper() .. " ", function() tab = name end, color, active and ui.color.accent)
      x = x + #name + 3
    end
    ui.text(x, 3, ("%d online, %d total"):format(rollout:onlineCount(), total)
      .. (unpaired > 0 and (", %d to pair"):format(unpaired) or ""), ui.color.dim, nil, width - x + 1)
    local rows = tab == "farms" and farms or deviceRows(strangers)
    ui.list(areas, 1, 4, width, height - 4 - LOG_ROWS, rows, views[tab])

    local log, lines = {}, server.lines
    for index = math.max(1, #lines - LOG_ROWS + 1), #lines do
      local color = lines[index].level == "alert" and ui.color.bad or ui.color.dim
      for _, part in ipairs(strings.wrap(lines[index].text, width - 2)) do log[#log + 1] = { text = part, color = color } end
    end
    for row = 1, LOG_ROWS do
      local line = log[#log - LOG_ROWS + row]
      ui.text(1, height - 1 - LOG_ROWS + row, line and " " .. line.text or "", line and line.color, nil, width)
    end
  end

  -- One device ------------------------------------------------------------

  local function drawDevice(width, height)
    local id, state = remote.id, remote:state()
    ui.header("        " .. rollout:name(id), state == "ready" and "ONLINE" or "", ui.color.good)
    ui.button(areas, 1, 1, " < BACK ", close, ui.color.background, ui.color.accent)
    ui.text(1, 2, "", nil, nil, width)
    local function message(text, color)
      for y = 3, height - 1 do ui.text(1, y, "", nil, nil, width) end
      panel:close()
      panel.areas = {}
      ui.text(1, 3, " " .. text, color, nil, width)
    end
    if state == "loading" then return message("Connecting...", ui.color.dim) end
    if state == "silent" then
      local device = rollout.devices[id]
      return message(device and rollout:isOnline(device) and "Does not answer. It may need an update"
        or "Not reachable", ui.color.warn)
    end
    if remote.pending then ui.text(1, 2, " Saving...", ui.color.dim, nil, width) end
    if remote.notice then ui.text(1, 2, " " .. remote.notice, ui.color.bad, nil, width) end
    -- During a rollout, a device may describe itself in a way this release does not know.
    local ok, err = pcall(panel.draw, panel, remote.description, 1, 3, width, height - 3)
    if not ok then message("Cannot be shown: " .. tostring(err), ui.color.bad) end
  end

  -- Main ------------------------------------------------------------------

  local function draw()
    local width, height = term.getSize()
    term.setCursorBlink(false)
    areas = {}
    if remote.id and not rollout.devices[remote.id] then close() end -- it was removed
    if remote.id then drawDevice(width, height) else drawLists(width, height, server.status()) end
    local visible = input:sub(-(width - 4))
    ui.text(1, height, " > " .. visible, ui.color.text, ui.color.panel, width)
    if panel and panel:isTyping() then return panel:showCursor() end
    term.setCursorPos(4 + #visible, height)
    term.setCursorBlink(true)
  end

  local function handle(event, a, b, c)
    if event == "baseos_status" or event == "term_resize" then return true end
    if event == "mouse_click" and ui.click(areas, b, c) then return true end
    if panel then
      if panel:event(event, a, b, c) then return true end
    elseif event == "mouse_scroll" then
      views[tab].scroll = (views[tab].scroll or 0) + a
      return true
    end
    if event == "char" or event == "paste" then input = input .. a return true end
    if event ~= "key" then return false end
    if a == keys.backspace then input = input:sub(1, -2) return true end
    if a == keys.up then input = previous return true end
    if (a == keys.enter or a == keys.numPadEnter) and input ~= "" then
      if panel then close() end -- so the answer is visible
      previous, input = input, ""
      server.submit(previous)
      return true
    end
    return false
  end

  while true do
    remote:tick()
    draw()
    local timer = os.startTimer(1)
    repeat
      local event, a, b, c = os.pullEvent()
      local done = event == "timer" and a == timer or handle(event, a, b, c)
    until done
    os.cancelTimer(timer)
  end
end

return M
