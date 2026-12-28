-- File helpers. Writes go to a second file first so a crash never leaves half a file.
local M = {}

function M.read(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local file = fs.open(path, "rb")
  if not file then return nil end
  local data = file.readAll()
  file.close()
  return data or ""
end

function M.write(path, data)
  local dir = fs.getDir(path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local file, err = fs.open(path, "wb")
  if not file then error("cannot write " .. path .. ": " .. tostring(err), 0) end
  local ok, writeErr = pcall(file.write, data)
  file.close()
  if not ok then error("cannot write " .. path .. ": " .. tostring(writeErr), 0) end
end

function M.saveTable(path, value)
  M.write(path .. ".new", textutils.serialize(value))
  if fs.exists(path) then fs.delete(path) end
  fs.move(path .. ".new", path)
end

function M.loadTable(path)
  for _, candidate in ipairs({ path, path .. ".new" }) do
    local data = M.read(candidate)
    local value = data and textutils.unserialize(data)
    if type(value) == "table" then return value end
  end
  return nil
end

return M
