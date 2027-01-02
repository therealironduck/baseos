-- BaseOS installer. On a new computer run:
--   wget run https://raw.githubusercontent.com/therealironduck/baseos/main/install.lua
-- Optional arguments: <server|farm|client|pocket> <name>
local REPO = settings.get("baseos.repo", "therealironduck/baseos")
local BRANCH = settings.get("baseos.branch", "main")
local RAW = settings.get("baseos.raw_url", "https://raw.githubusercontent.com")
local BASE = "/baseos"
local RELEASES = BASE .. "/releases"

local function fail(message)
  printError(message)
  error()
end

local modules = {}
local function load_module(name)
  if modules[name] then return modules[name] end
  local url = ("%s/%s/%s/src/%s.lua"):format(RAW, REPO, BRANCH, name:gsub("%.", "/"))
  local response, err = http.get(url)
  if not response then error("cannot download " .. url .. ": " .. tostring(err), 0) end
  local source = response.readAll()
  response.close()
  local env = setmetatable({ require = load_module }, { __index = _G })
  local chunk, syntaxError = load(source, "=" .. name, nil, env)
  if not chunk then error(syntaxError, 0) end
  modules[name] = chunk()
  return modules[name]
end

local program, label = ...
print("BaseOS installer")
if not term.isColor() then
  printError("This is not an advanced computer. BaseOS needs one, because everything is controlled by clicking.")
end
local PROGRAMS = { server = true, farm = true, client = true, pocket = true }
if pocket and not program then program = "pocket" end
while not PROGRAMS[program] do
  write("Type (server/farm/client/pocket): ")
  program = read():lower()
end
if not label then
  write("Name of this computer: ")
  label = read()
end
if label == "" then label = program .. " " .. os.getComputerID() end

local ok, err = pcall(function()
  print("Loading installer files...")
  local files = load_module("lib.files")
  local releases = load_module("lib.releases")
  local manifest, fetch

  -- Clients install from the BaseOS server, so they match everyone else and do not
  -- use up GitHub's request limit.
  if program ~= "server" then
    local net, link = load_module("lib.net"), load_module("lib.link")
    print("Looking for the BaseOS server...")
    local answer, problem = net.request("manifest", {}, 3, 3)
    if not answer then error(problem .. ". Attach an ender modem and start the server first", 0) end
    manifest = answer
    fetch = function(path, info) return link.fetchFile(manifest.version, path, info) end
  else
    local github = load_module("lib.github")
    print("Looking up the latest version...")
    manifest = github.manifest(github.latest())
    fetch = function(path) return github.file(manifest.version, path) end
  end

  if not (manifest.files and manifest.files["programs/" .. program .. ".lua"]) then
    error("the server is too old for the type '" .. program .. "'. Type 'update' on it first", 0)
  end
  print("Installing " .. manifest.version:sub(1, 7) .. "...")
  releases.install(RELEASES, manifest, function(path, info)
    print("  " .. path)
    return fetch(path, info)
  end)

  local loader = assert(files.read(fs.combine(RELEASES, manifest.version, "boot.lua")), "boot.lua is missing")
  local old = files.read("/startup.lua")
  if old and not old:find("BaseOS boot loader", 1, true) then
    local backup = "/startup.before-baseos.lua"
    if fs.exists(backup) then fs.delete(backup) end
    fs.move("/startup.lua", backup)
    print("Your old startup.lua is now " .. backup)
  end
  local device = files.loadTable(BASE .. "/device.tbl") or {}
  device.program, device.label = program, label
  files.saveTable(BASE .. "/device.tbl", device)
  files.saveTable(BASE .. "/boot.tbl", { active = manifest.version })
  if program == "server" and fs.exists(BASE .. "/data/rollout.tbl") then
    fs.delete(BASE .. "/data/rollout.tbl")
  end
  files.write("/startup.lua", loader)
  releases.prune(RELEASES, { manifest.version })
end)
if not ok then fail("Installation failed: " .. tostring(err)) end

os.setComputerLabel(label)
print("Done. Starting BaseOS...")
sleep(1)
os.reboot()
