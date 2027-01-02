-- Redstone outputs: the sides of this computer and of Redstone Relays on wired modems.
-- An output is saved as "left" or "redstone_relay_0/left".
local M = {}

local TICK = 50 -- milliseconds

local function short(relay)
  local number = relay:match("^redstone_relay_(%d+)$")
  return "relay " .. (number or relay)
end

-- All outputs as options of a setting.
function M.options()
  local list = { { "", "not set" } }
  for _, side in ipairs(redstone.getSides()) do list[#list + 1] = { side, side } end
  local relays = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "redstone_relay") then relays[#relays + 1] = name end
  end
  table.sort(relays)
  for _, name in ipairs(relays) do
    for _, side in ipairs(redstone.getSides()) do
      list[#list + 1] = { name .. "/" .. side, short(name) .. " " .. side }
    end
  end
  return list
end

-- Returns nil and the reason if the output cannot be controlled.
function M.write(output, on)
  local relay, side = output:match("^(.+)/(%a+)$")
  if not relay then
    local ok, err = pcall(redstone.setOutput, output, on)
    if not ok then return nil, tostring(err) end
    return true
  end
  -- Calling a missing peripheral is no error, it just does nothing.
  if not peripheral.hasType(relay, "redstone_relay") then return nil, short(relay) .. " is missing" end
  local ok, err = pcall(peripheral.call, relay, "setOutput", side, on)
  if not ok then return nil, short(relay) .. ": " .. tostring(err) end
  return true
end

-- Whether a pulsing output is on at `now` (milliseconds). `state` belongs to one output
-- and is empty at first. `state.at` tells when the output changes next.
function M.pulse(state, now, onSecs, offSecs)
  if not state.at then
    state.on, state.at = true, now + onSecs * 1000
  elseif now >= state.at - TICK / 2 then
    state.on = not state.on
    state.at = now + (state.on and onSecs or offSecs) * 1000
  end
  return state.on
end

return M
