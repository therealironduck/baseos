-- Screen of the server: lists of devices and farms, the settings of a device, who may do
-- what, the log and a command line. With an admin password, only the lists are always
-- visible. `server` gives access to what it shows:
--   rollout, viewer, pages, access, lines, strangers(), status(), submit(text) and
--   wrongPassword()
local strings = require("cc.strings")
local config = require("config")
local lock = require("lib.lock")
local overview = require("server.overview")
local ui = require("lib.ui")
local M = {}

local INPUT = { mouse_click = true, mouse_scroll = true, key = true, char = true, paste = true }
local LOG_ROWS = 4 -- at least, it also uses what the list leaves free
-- Devices that need attention come first.
local RANK = { failed = 1, missing = 2, ["approve?"] = 3, unpaired = 4, error = 5, testing = 6, outdated = 7, offline = 8, ok = 9 }

function M.run(server)
  local rollout, viewer, pages, access = server.rollout, server.viewer, server.pages, server.access
  local input, previous = "", ""
  local tab, views = "devices", { devices = {}, farms = {} }
  local areas = {}
  local used, refused = os.epoch("utc"), false -- last input, and whether somebody has to unlock first
  lock.locked = access:hasPassword()

  -- Locking ---------------------------------------------------------------

  local function lockScreen()
    viewer:close()
    pages:close()
    lock.locked, refused, input, previous = true, false, "", ""
  end

  -- Makes an action possible only while the screen is unlocked.
  local function protected(action)
    return function()
      if lock.locked then refused = true else action() end
    end
  end

  -- The screen that covers the lists, if any.
  local function opened()
    return viewer:id() and viewer or pages:isOpen() and pages or nil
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
        action = entries[id] ~= strangers[id] and protected(function() viewer:open(id) end) or nil,
        draw = function(x, y, width, background)
          local entry = entries[id]
          local status, color = describe(id)
          ui.text(x, y, ui.DOT, ui.color[color], background, 2)
          ui.text(x + 2, y, entry.label or entry.program or "?", nil, background, width - 26)
          ui.text(x + width - 23, y, "#" .. id, ui.color.dim, background, 6)
          ui.text(x + width - 17, y, (entry.version or "?"):sub(1, 7), ui.color.dim, background, 9)
          ui.text(x + width - 8, y, status, ui.color[color], background, 8)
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
        action = protected(function() viewer:open(farm.id) end),
        draw = function(x, y, width, background)
          local name = math.floor(width * 0.36)
          ui.text(x, y, ui.DOT, ui.color[farm.color], background, 2)
          ui.text(x + 2, y, farm.name, nil, background, name - 3)
          ui.text(x + name, y, farm.text, ui.color[farm.color], background, 9)
          ui.text(x + name + 9, y, farm.reason, ui.color.dim, background, width - name - 9)
        end,
      }
    end
    if #rows == 0 then
      rows[1] = ui.line("No farms yet. Run the installer and choose 'farm'")
    end
    return rows, problems
  end

  local function drawLists(width, height, status)
    local state = rollout.state
    local general = overview.status(rollout)
    local activity, color = general.text, general.color
    local problem = status.modems == 0 and "No modem attached"
      or not status.busy and state.phase == "idle" and state.problem
    if problem then activity, color = problem, "bad"
    elseif status.busy or state.phase ~= "idle" then activity, color = status.busy or "Rollout: " .. state.phase, "accent" end
    local name, notices = status.name or "BaseOS server", {}
    -- Long messages do not fit next to the name.
    local separate = problem or #name + #activity + 8 > width
    if separate then ui.notice(notices, { { activity, color } }, width) end
    ui.header(name, { right = not separate and activity or "", color = color, dot = true })
    local y = ui.rows(1, ui.HEADER + 1, width, notices, 5)
    if not separate then
      ui.text(1, y, "", nil, nil, width)
      y = y + 1
    end

    local strangers, unpaired, total = server.strangers(), 0, 0
    for _ in pairs(strangers) do unpaired = unpaired + 1 end
    for _ in pairs(rollout.devices) do total = total + 1 end
    local farms, farmProblems = farmRows()
    ui.text(1, y, "", nil, nil, width)
    local x = 2
    for _, name in ipairs({ "devices", "farms", "access" }) do
      local style = name == tab and "accent" or name == "farms" and farmProblems and "bad" or nil
      ui.button(areas, x, y, name:upper(), name == "access" and protected(function() pages:open() end) or function() tab = name end, style)
      if not separate then ui.pillTop(x, y, #name, ui.color[style or "raised"]) end
      x = x + #name + 3
    end
    local counts = unpaired > 0 and unpaired .. " to pair" or ("%d/%d online"):format(rollout:onlineCount(), total)
    ui.text(math.max(x, width - 1 - #counts), y, counts, ui.color.dim, nil, width - x)
    y = y + 1

    local rows = {}
    ui.card(rows, tab == "farms" and farms or deviceRows(strangers))
    local free = height - y
    local listRows = math.max(1, math.min(#rows, free - LOG_ROWS))
    ui.list(areas, 1, y, width, listRows, rows, views[tab])
    y = y + listRows

    local logRows = free - listRows
    local log, lines = {}, server.lines
    for index = math.max(1, #lines - logRows + 1), #lines do
      local alert = lines[index].level == "alert"
      for part, text in ipairs(strings.wrap(lines[index].text, width - 5)) do
        log[#log + 1] = { text = text, alert = alert, first = part == 1 }
      end
    end
    for row = 1, logRows do
      local line = log[#log - logRows + row] or { text = "" }
      ui.text(1, y + row - 1, line.first and "  " .. ui.DOT or "", line.alert and ui.color.bad or ui.color.raised, nil, 4)
      ui.text(5, y + row - 1, line.text, line.alert and ui.color.bad or ui.color.dim, nil, width - 4)
    end
  end

  -- Main ------------------------------------------------------------------

  local function draw()
    local width, height = term.getSize()
    local visible, status = input:sub(-(width - 4)), server.status()
    local version = ("port %d  %s%s "):format(status.port, status.version:sub(1, 7), status.trial and " testing" or "")
    term.setCursorBlink(false)
    areas = {}
    if viewer:id() and not rollout.devices[viewer:id()] then viewer:close() end -- it was removed
    local open = opened()
    if open then open:draw(height - 1) else drawLists(width, height, status) end
    local hint, color = "Type a command", "dim"
    if lock.locked then
      visible = ("*"):rep(#visible)
      hint, color = "Locked. Type the password", refused and "warn" or "dim"
    end
    ui.text(1, height, " > ", ui.color.accent, ui.color.panel)
    ui.text(4, height, input == "" and hint or visible,
      ui.color[input == "" and color or "text"], ui.color.panel, width - 3)
    if access:hasPassword() and not lock.locked then
      ui.button(areas, width - 6, height, "LOCK", lockScreen, nil, ui.color.panel)
    elseif math.max(#visible, input == "" and #hint or 0) + 5 + #version < width then
      ui.text(width - #version + 1, height, version, ui.color.dim, ui.color.panel)
    end
    if open and open:isTyping() then return open:showCursor() end
    term.setCursorPos(4 + #visible, height)
    term.setCursorBlink(true)
  end

  local function handle(event, a, b, c)
    if event == "baseos_status" or event == "term_resize" then return true end
    if INPUT[event] then used = os.epoch("utc") end
    local open = opened()
    if open and open:event(event, a, b, c) then return true end
    if event == "mouse_click" then return ui.click(areas, b, c) end
    if event == "mouse_scroll" and not open then
      views[tab].scroll = (views[tab].scroll or 0) + a
      return true
    end
    if event == "char" or event == "paste" then input = input .. a return true end
    if event ~= "key" then return false end
    if a == keys.backspace then input = input:sub(1, -2) return true end
    if a == keys.up then input = previous return true end
    if (a == keys.enter or a == keys.numPadEnter) and input ~= "" then
      if lock.locked then
        if access:checkPassword(input) then lock.locked = false else server.wrongPassword() end
        input, refused = "", false
        return true
      end
      viewer:close() -- so the answer is visible
      pages:close()
      previous, input = input, ""
      server.submit(previous)
      return true
    end
    return false
  end

  while true do
    viewer.remote:tick()
    if not lock.locked and access:hasPassword() and os.epoch("utc") - used > config.lock_secs * 1000 then lockScreen() end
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
