-- Reads releases straight from GitHub. A release is the `src` folder of one commit.
local config = require("config")
local M = {}

local ATTEMPTS = 3

local function get(url, headers)
  local lastError
  for attempt = 1, ATTEMPTS do
    local response, err, failed = http.get({ url = url, headers = headers, binary = true })
    if response then
      local body = response.readAll() or ""
      response.close()
      return body
    end
    lastError = err
    if failed then
      local status = failed.getResponseCode()
      failed.close()
      if status == 403 or status == 429 then
        error("GitHub's hourly request limit is used up, try again later", 0)
      end
      if status == 404 then error("not found: " .. url, 0) end
    end
    if attempt < ATTEMPTS then sleep(attempt) end
  end
  error("download failed: " .. tostring(lastError) .. " (" .. url .. ")", 0)
end

local function api(path, accept)
  return get(config.api_url .. "/repos/" .. config.repo .. path,
    { ["User-Agent"] = "BaseOS", Accept = accept or "application/vnd.github+json" })
end

function M.latest()
  local sha = api("/commits/" .. config.branch, "application/vnd.github.sha"):match("^%s*(%x+)%s*$")
  if not sha or #sha ~= 40 then error("unexpected answer from GitHub", 0) end
  return sha
end

function M.manifest(version)
  local tree = textutils.unserializeJSON(api("/git/trees/" .. version .. "?recursive=1"))
  if type(tree) ~= "table" or type(tree.tree) ~= "table" or tree.truncated == true then
    error("could not read the file list from GitHub", 0)
  end
  local manifest = { version = version, files = {} }
  for _, entry in ipairs(tree.tree) do
    local path = entry.type == "blob" and entry.path:match("^src/(.+)$")
    if path then manifest.files[path] = { sha = entry.sha, size = entry.size } end
  end
  return manifest
end

function M.file(version, path)
  return get(config.raw_url .. "/" .. config.repo .. "/" .. version .. "/src/" .. path)
end

return M
