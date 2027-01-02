-- Pocket computer: shows the state of the base and controls the farms. Everything goes
-- through the server, so a lost pocket computer only has to be forgotten there.
local App = require("lib.app")
local net = require("lib.net")
local ui = require("lib.ui")
local Viewer = require("lib.viewer")

local POLL_SECS = 4
local GONE = "The server does not answer. Farms cannot be controlled without it"

return function(ctx, device)
  local app
  local view, areas = "home", {}
  local scroll = { scroll = 0 }
  local base, problem -- what the server said last, or why it did not

  local viewer = Viewer.new({
    now = function() return os.epoch("utc") end,
    send = function(id, message) net.toServer({ t = "relay", body = { to = id, message = message } }) end,
    name = function(id)
      for _, farm in ipairs(base and base.farms or {}) do if farm.id == id then return farm.name end end
      return "#" .. id
    end,
    silent = function(id)
      if not base then return GONE end
      for _, farm in ipairs(base.farms) do
        if farm.id == id and farm.rank == 3 then return "Does not answer. It may need an update" end
      end
      return "Not reachable"
    end,
  })

  local function go(to)
    view, scroll.scroll = to, 0
    os.queueEvent("baseos_poll")
  end

  -- Server ------------------------------------------------------------------

  local function poll()
    while true do
      if net.hasKey("server") then
        local answer, err, trust = net.request("overview", {}, 3, 1)
        local valid = trust == "signed" and type(answer.farms) == "table" and type(answer.status) == "table"
        base, problem = valid and answer or nil, err
      else
        base, problem = nil, nil
      end
      os.queueEvent("baseos_status")
      local timer = os.startTimer(POLL_SECS)
      repeat local event, a = os.pullEvent() until event == "timer" and a == timer or event == "baseos_poll"
      os.cancelTimer(timer)
    end
  end

  local function listen()
    local own = net.channel(os.getComputerID())
    while true do
      local _, _, channel, _, raw = os.pullEvent("modem_message")
      if channel == own then
        local message, trust = net.fromServer(raw)
        if message and trust == "signed" and message.t == "panel" and type(message.body) == "table" then
          viewer.remote:receive(message.body.from, message.body)
          os.queueEvent("baseos_status")
        end
      end
    end
  end

  -- Screens -----------------------------------------------------------------

  local function title(text)
    ui.header(text, { back = function() go("home") end, areas = areas })
  end

  -- A large button that leads to another screen.
  local function tile(rows, text, right, hint, action)
    ui.card(rows, { ui.line(text, right .. " >", "accent", "accent"), ui.line(hint) }, nil, action)
  end

  local function homeRows(width)
    local rows = {}
    if base then ui.notice(rows, { { ui.DOT .. " " .. base.status.text, base.status.color } }, width) end
    if base and base.needsPlayer then
      ui.notice(rows, { { "Belongs to nobody yet. An admin chooses the player on the server", "warn" } }, width)
    end
    local notes = (app.link.code or app.link.activity or ctx.failed or not base) and app:notes() or {}
    -- The normal report may not have noticed yet that the server is gone.
    if #notes == 0 and not base then
      notes = { { problem and "Server: " .. problem or "Connecting to the server...", "warn" } }
    end
    ui.notice(rows, notes, width)
    local running = 0
    for _, farm in ipairs(base and base.farms or {}) do if farm.color == "good" then running = running + 1 end end
    tile(rows, "FARMS", base and tostring(#base.farms) or "", base and running .. " running" or "Not reachable",
      function() go("farms") end)
    local owner = base and type(base.player) == "string" and "Belongs to " .. base.player
    tile(rows, "THIS COMPUTER", "", owner or "Name and updates", function() go("self") end)
    return rows
  end

  local function farmRows(width)
    local rows = {}
    if not base then ui.notice(rows, { { GONE, "warn" } }, width) return rows end
    for _, farm in ipairs(base.farms) do
      local content = { { draw = function(x, y, inner, background)
        ui.text(x, y, ui.DOT, ui.color[farm.color], background, 2)
        ui.text(x + 2, y, farm.name, nil, background, inner - #farm.text - 3)
        ui.text(x + inner - #farm.text, y, farm.text, ui.color[farm.color], background)
      end } }
      if farm.rank < 3 then content[2] = ui.line("  " .. farm.reason) end
      ui.card(rows, content, nil, function() viewer:open(farm.id) end)
    end
    if #rows == 0 then ui.notice(rows, { { "No farms yet. Run the installer and choose 'farm'", "dim" } }, width) end
    return rows
  end

  local function draw()
    local width, height = term.getSize()
    term.setCursorBlink(false)
    term.setBackgroundColor(ui.color.background)
    areas = {}
    if viewer:id() then
      viewer:draw(height)
      if viewer:isTyping() then viewer:showCursor() end
      return
    end
    local top, rows = ui.HEADER + 1, nil
    if view == "self" then
      title("THIS COMPUTER")
      app.panel:draw(app:describe(), 1, top, width, height - top + 1)
      return app.panel:showCursor()
    elseif view == "farms" then
      title("FARMS")
      rows = farmRows(width)
    else
      ui.header(app.label, { right = base and "ONLINE" or "OFFLINE", color = base and "good" or "warn", dot = true })
      rows = homeRows(width)
    end
    ui.list(areas, 1, top, width, height - top + 1, rows, scroll)
  end

  local function handle(event, a, b, c)
    if event == "baseos_status" or event == "term_resize" then return true end
    if viewer:id() then return viewer:event(event, a, b, c) end
    if event == "mouse_click" and ui.click(areas, b, c) then return true end
    if view == "self" then return app.panel:event(event, a, b, c) end
    if event == "mouse_scroll" then
      scroll.scroll = scroll.scroll + a
      return true
    end
    return false
  end

  local function screen()
    ui.setup()
    while true do
      viewer.remote:tick()
      draw()
      app:publish()
      local timer = os.startTimer(1)
      repeat
        local event, a, b, c = os.pullEvent()
      until event == "timer" and a == timer or handle(event, a, b, c)
      os.cancelTimer(timer)
    end
  end

  app = App.new(ctx, device, { screen = screen })
  parallel.waitForAny(poll, listen, app:tasks())
end
