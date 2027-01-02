-- While a computer is locked, Ctrl+T does not stop BaseOS, because the shell would offer
-- everything that is locked. Each program decides itself what else is not allowed.
local M = { locked = false }

-- Replaces os.pullEvent, which all programs and sleep() use. Returns how to undo that.
function M.guard()
  local original = os.pullEvent
  function os.pullEvent(filter)
    while true do
      local event = table.pack(os.pullEventRaw(filter))
      if event[1] ~= "terminate" then return table.unpack(event, 1, event.n) end
      if not M.locked then error("Terminated", 0) end
    end
  end
  return function() os.pullEvent = original end
end

return M
