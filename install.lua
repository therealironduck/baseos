-- BaseOS installer. On a new computer run:
--   wget run https://raw.githubusercontent.com/therealironduck/baseos/main/install.lua
-- Optional arguments: <server|farm|storage|client|pocket> <name> <server to use, or port of a new server>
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

local program, label, target = ...
local asking = label == nil
print("BaseOS installer")
if not term.isColor() then
  printError("This is not an advanced computer. BaseOS needs one, because everything is controlled by clicking.")
end
local PROGRAMS = { server = true, farm = true, storage = true, client = true, pocket = true }
if pocket and not program then program = "pocket" end
while not PROGRAMS[program] do
  write("Type (server/farm/storage/client/pocket): ")
  program = read():lower()
end
if not label then
  write(program == "server" and "Name of your base, shown to others: " or "Name of this computer: ")
  label = read()
end
if label == "" then label = program .. " " .. os.getComputerID() end

-- Lets the user pick one of several servers. Returns the chosen one.
local function chooseServer(servers, previous)
  local wanted = target or (previous and tostring(previous.id))
  local list, problem
  print("Looking for BaseOS servers...")
  for _ = 1, 6 do
    list, problem = servers.scan(2)
    if not list then error(problem .. ". Attach an ender modem first", 0) end
    if #list > 0 and (not wanted or servers.find(list, wanted)) then break end
  end
  if #list == 0 then error("no server answers. Start it first, and type 'update' on it if it is an old one", 0) end
  if target then
    return servers.find(list, target) or error("there is no server called '" .. target .. "'", 0)
  end
  if #list == 1 and (not previous or previous.id == list[1].id) then return list[1] end
  local default = previous and servers.find(list, tostring(previous.id))
  if previous and not default then print("This computer's server '" .. previous.name .. "' does not answer.") end
  for index, info in ipairs(list) do
    print((" %d  %s (#%d)%s"):format(index, info.name, info.id,
      info.distance and (", %d blocks"):format(info.distance) or ""))
  end
  while true do
    write(default and "Server (Enter for " .. default.name .. "): " or "Number of your server: ")
    local answer = read()
    if answer == "" and default then return default end
    if list[tonumber(answer)] then return list[tonumber(answer)] end
  end
end

-- Returns the port for a new server. Without an answer it keeps the one it had.
local function choosePort(net, servers, old)
  print("Looking for other BaseOS servers...")
  local list = servers.scan(2) or {}
  for _, info in ipairs(list) do print(("  %s (#%d) uses port %d"):format(info.name, info.id, info.port)) end
  local default = servers.freePort(list, old or net.DEFAULT_PORT)
  local function problem(port)
    if not servers.isPort(port) then return "A port is a number from 1 to 9999, except " .. net.DISCOVERY end
    local user = servers.userOf(list, port)
    return user and "Port " .. port .. " is used by " .. user.name
  end
  if target then
    local port = tonumber(target)
    if problem(port) then error(problem(port), 0) end
    return port
  end
  while asking do
    write("Port (Enter for " .. default .. "): ")
    local answer = read()
    if answer == "" then break end
    local port = tonumber(answer)
    if not problem(port) then return port end
    printError(problem(port))
  end
  return default
end

local ok, err = pcall(function()
  print("Loading installer files...")
  local files = load_module("lib.files")
  local releases = load_module("lib.releases")
  local net, servers = load_module("lib.net"), load_module("lib.servers")
  local device = files.loadTable(BASE .. "/device.tbl") or {}
  local manifest, fetch, server, port

  -- Clients install from the BaseOS server, so they match everyone else and do not
  -- use up GitHub's request limit.
  if program ~= "server" then
    local link = load_module("lib.link")
    server = chooseServer(servers, device.server)
    net.useServer(server.id, server.port)
    print("Using the server '" .. server.name .. "' (#" .. server.id .. ")")
    local answer, problem = net.request("manifest", {}, 3, 3)
    if not answer then error(problem, 0) end
    manifest = answer
    fetch = function(path, info) return link.fetchFile(manifest.version, path, info) end
  else
    local github = load_module("lib.github")
    port = choosePort(net, servers, device.program == "server" and device.port or nil)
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
  -- Keys from another server are of no use anymore.
  if server and device.server and device.server.id ~= server.id then
    for _, name in ipairs({ "key.tbl", "stock.tbl" }) do
      if fs.exists(BASE .. "/data/" .. name) then fs.delete(BASE .. "/data/" .. name) end
    end
  end
  device.program, device.label = program, label
  device.port, device.server = port, server and servers.check(server)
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
