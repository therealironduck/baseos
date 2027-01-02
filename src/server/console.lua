-- Screen of the server: lists of devices and farms, the settings of a device, the log and
-- a command line. `server` gives access to what it shows:
--   rollout, viewer, lines, strangers(), status() and submit(text)
local strings = require("cc.strings")
local overview = require("server.overview")
local ui = require("lib.ui")
local M = {}

local LOG_ROWS = 5 -- at least, it also uses what the list leaves free
-- Devices that need attention come first.
local RANK = { failed = 1, missing = 2, ["approve?"] = 3, unpaired = 4, error = 5, testing = 6, outdated = 7, offline = 8, ok = 9 }

function M.run(server)
  local rollout, viewer = server.rollout, server.viewer
  local input, previous = "", ""
  local tab, views = "devices", { devices = {}, farms = {} }
  local areas = {}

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
        action = entries[id] ~= strangers[id] and function() viewer:open(id) end or nil,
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

  local function farmRows()
    local farms, rows = overview.farms(rollout), {}
    local problems = farms[1] ~= nil and farms[1].rank == 1
    for _, farm in ipairs(farms) do
      rows[#rows + 1] = {
        action = function() viewer:open(farm.id) end,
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
    local free = height - 4
    local listRows = math.max(1, math.min(#rows + 1, free - LOG_ROWS))
    local logRows = free - listRows
    ui.list(areas, 1, 4, width, listRows, rows, views[tab])

    local log, lines = {}, server.lines
    for index = math.max(1, #lines - logRows + 1), #lines do
      local color = lines[index].level == "alert" and ui.color.bad or ui.color.dim
      for _, part in ipairs(strings.wrap(lines[index].text, width - 2)) do log[#log + 1] = { text = part, color = color } end
    end
    for row = 1, logRows do
      local line = log[#log - logRows + row]
      ui.text(1, height - 1 - logRows + row, line and " " .. line.text or "", line and line.color, nil, width)
    end
  end

  -- Main ------------------------------------------------------------------

  local function draw()
    local width, height = term.getSize()
    term.setCursorBlink(false)
    areas = {}
    if viewer:id() and not rollout.devices[viewer:id()] then viewer:close() end -- it was removed
    if viewer:id() then viewer:draw(height - 1) else drawLists(width, height, server.status()) end
    local visible = input:sub(-(width - 4))
    ui.text(1, height, " > " .. visible, ui.color.text, ui.color.panel, width)
    if viewer:isTyping() then return viewer:showCursor() end
    term.setCursorPos(4 + #visible, height)
    term.setCursorBlink(true)
  end

  local function handle(event, a, b, c)
    if event == "baseos_status" or event == "term_resize" then return true end
    if viewer:id() then
      if viewer:event(event, a, b, c) then return true end
    elseif event == "mouse_click" then
      return ui.click(areas, b, c)
    elseif event == "mouse_scroll" then
      views[tab].scroll = (views[tab].scroll or 0) + a
      return true
    end
    if event == "char" or event == "paste" then input = input .. a return true end
    if event ~= "key" then return false end
    if a == keys.backspace then input = input:sub(1, -2) return true end
    if a == keys.up then input = previous return true end
    if (a == keys.enter or a == keys.numPadEnter) and input ~= "" then
      if viewer:id() then viewer:close() end -- so the answer is visible
      previous, input = input, ""
      server.submit(previous)
      return true
    end
    return false
  end

  while true do
    viewer.remote:tick()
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
