-- Pocket computer: shows the state of the base and controls the farms. Everything goes
-- through the server, so a lost pocket computer only has to be forgotten there.
local App = require("lib.app")
local net = require("lib.net")
local ui = require("lib.ui")
local Viewer = require("lib.viewer")

local POLL_SECS = 4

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
      if not base then return "The server does not answer. Farms cannot be controlled without it" end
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

  local function row(text, right, color, action)
    return { action = action, draw = function(x, y, width)
      ui.text(x, y, "", nil, nil, width)
      ui.text(x, y, " " .. text, nil, nil, width - #right - 2)
      ui.text(x + width - #right - 1, y, right .. " ", color)
    end }
  end

  local function title(text)
    ui.header("        " .. text)
    ui.button(areas, 1, 1, " < BACK ", function() go("home") end, ui.color.background, ui.color.accent)
  end

  -- Returns the first free line.
  local function drawNotes(y, width)
    for _, note in ipairs(app:notes()) do
      y = y + ui.paragraph(2, y, note[1], ui.color[note[2]], width - 2)
    end
    return y
  end

  local function drawHome(width, height)
    ui.header(app.label, base and "ONLINE" or "OFFLINE", base and ui.color.good or ui.color.warn)
    local y = 3
    if base then
      ui.text(2, y, base.status.text, ui.color[base.status.color], nil, width - 2)
      y = y + 1
    end
    if app.link.code or app.link.activity or ctx.failed or not base then
      local before = y
      y = drawNotes(y, width)
      -- The normal report may not have noticed yet that the server is gone.
      if y == before and not base then
        y = y + ui.paragraph(2, y, problem and "Server: " .. problem or "Connecting to the server...", ui.color.warn, width - 2)
      end
    end
    local function entry(text, right, action)
      y = y + 1
      ui.text(1, y, " " .. text, ui.color.accent, ui.color.panel, width)
      ui.text(width - #right, y, right, ui.color.text, ui.color.panel)
      ui.area(areas, 1, y, width, 1, action)
      y = y + 1
    end
    if y + 4 <= height then
      entry("FARMS", base and tostring(#base.farms) or "", function() go("farms") end)
      entry("THIS COMPUTER", "", function() go("self") end)
    end
  end

  local function drawFarms(width, height)
    title("FARMS")
    if not base then
      ui.paragraph(2, 3, "The server does not answer. Farms cannot be controlled without it", ui.color.warn, width - 2)
      return
    end
    local rows = {}
    for _, farm in ipairs(base.farms) do
      local function open() viewer:open(farm.id) end
      rows[#rows + 1] = row(farm.name, farm.text, ui.color[farm.color], open)
      if farm.rank < 3 then
        rows[#rows + 1] = { action = open, draw = function(x, y, inner) ui.text(x, y, "  " .. farm.reason, ui.color.dim, nil, inner) end }
      end
    end
    if #rows == 0 then return ui.paragraph(2, 3, "No farms yet. Run the installer and choose 'farm'", ui.color.dim, width - 2) end
    ui.list(areas, 1, 3, width, height - 2, rows, scroll)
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
    for y = 2, height do ui.text(1, y, "", nil, nil, width) end
    if view == "farms" then return drawFarms(width, height) end
    if view == "home" then return drawHome(width, height) end
    title("THIS COMPUTER")
    app.panel:draw(app:describe(), 1, 3, width, height - 2)
    app.panel:showCursor()
  end

  local function handle(event, a, b, c)
    if event == "baseos_status" or event == "term_resize" then return true end
    if viewer:id() then return viewer:event(event, a, b, c) end
    if event == "mouse_click" and ui.click(areas, b, c) then return true end
    if view == "self" then return app.panel:event(event, a, b, c) end
    if view == "farms" and event == "mouse_scroll" then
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
