-- Installs releases into <dir>/<version>. A release only appears under its final
-- name once every file has been checked.
local files = require("lib.files")
local sha1 = require("lib.sha1")
local M = {}

local MANIFEST = ".manifest"

local function breathe()
  os.queueEvent("baseos_yield")
  os.pullEvent("baseos_yield")
end

function M.checkManifest(manifest)
  if type(manifest) ~= "table" or type(manifest.files) ~= "table" then
    error("invalid file list", 0)
  end
  if type(manifest.version) ~= "string" or not manifest.version:match("^%x+$") then
    error("invalid version", 0)
  end
  for path, info in pairs(manifest.files) do
    if type(path) ~= "string" or path == "" or path:find("..", 1, true)
      or path:find("[^%w%._%-/]") or path:sub(1, 1) == "/"
      or type(info) ~= "table" or type(info.sha) ~= "string" or type(info.size) ~= "number" then
      error("invalid entry in file list: " .. tostring(path), 0)
    end
  end
  if not manifest.files["main.lua"] then error("release has no main.lua", 0) end
  return manifest
end

function M.manifest(dir, version)
  return files.loadTable(fs.combine(dir, version, MANIFEST))
end

local function intact(path, info)
  if not fs.exists(path) or fs.isDir(path) or fs.getSize(path) ~= info.size then return nil end
  local data = files.read(path)
  breathe()
  return sha1.gitBlob(data) == info.sha and data or nil
end

function M.isIntact(dir, version)
  local manifest = M.manifest(dir, version)
  if not manifest or manifest.version ~= version then return false end
  for path, info in pairs(manifest.files) do
    if not intact(fs.combine(dir, version, path), info) then return false end
  end
  return true
end

-- fetch(path, info) must return the file's content. Files that did not change are
-- copied from the release named in `reuse`.
function M.install(dir, manifest, fetch, reuse)
  M.checkManifest(manifest)
  local version = manifest.version
  if M.isIntact(dir, version) then return version end
  local target = fs.combine(dir, version)
  local temp = target .. ".tmp"
  if fs.exists(temp) then fs.delete(temp) end

  local paths = {}
  for path in pairs(manifest.files) do paths[#paths + 1] = path end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local info = manifest.files[path]
    local data = reuse and intact(fs.combine(dir, reuse, path), info)
    if not data then
      data = fetch(path, info)
      if type(data) ~= "string" or #data ~= info.size or sha1.gitBlob(data) ~= info.sha then
        error("damaged download: " .. path, 0)
      end
    end
    files.write(fs.combine(temp, path), data)
    breathe()
  end
  files.saveTable(fs.combine(temp, MANIFEST), manifest)
  if fs.exists(target) then fs.delete(target) end
  fs.move(temp, target)
  return version
end

-- Whether two releases consist of the same files.
function M.sameFiles(a, b)
  for path, info in pairs(a.files) do
    if not b.files[path] or b.files[path].sha ~= info.sha then return false end
  end
  for path in pairs(b.files) do if not a.files[path] then return false end end
  return true
end

-- Delete every release that is not listed in `keep`.
function M.prune(dir, keep)
  local wanted = {}
  for _, version in pairs(keep) do wanted[version] = true end
  if not fs.isDir(dir) then return end
  for _, name in ipairs(fs.list(dir)) do
    if not wanted[name] then fs.delete(fs.combine(dir, name)) end
  end
end

return M
