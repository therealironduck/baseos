-- What the server tells about the whole base, for its own screen and for pocket computers.
local M = {}

-- What a farm last said about itself, unless it is gone. Lower ranks need attention.
local function farmState(rollout, device)
  local status, color = rollout:describe(device)
  if device.missing then return 1, "MISSING", color, "Not reachable" end
  if not rollout:isOnline(device) then return 2, status:upper(), "warn", "Not reachable" end
  local state = device.state or {}
  return state.alert and 1 or 3, state.text or "?", state.color or "dim", state.reason or ""
end

-- All farms, problems first and then by name.
function M.farms(rollout)
  local farms = {}
  for id, device in pairs(rollout.devices) do
    if device.farm then
      local rank, text, color, reason = farmState(rollout, device)
      farms[#farms + 1] = { id = id, name = device.label or "?", rank = rank, text = text, color = color, reason = reason }
    end
  end
  table.sort(farms, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
    return a.id < b.id
  end)
  return farms
end

-- One line about everything: { text, color }.
function M.status(rollout)
  local state, problems = rollout.state, 0
  if state.phase ~= "idle" then return { text = "Update is running", color = "accent" } end
  for _, device in pairs(rollout.devices) do
    if device.missing or rollout:isOnline(device) and device.state and device.state.alert then problems = problems + 1 end
  end
  if problems > 0 then return { text = problems == 1 and "1 problem" or problems .. " problems", color = "bad" } end
  if state.problem then return { text = "Last update failed", color = "bad" } end
  return { text = "All systems ready", color = "good" }
end

return M
