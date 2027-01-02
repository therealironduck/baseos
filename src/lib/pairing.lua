-- Device side of pairing: keeps the key it shares with the server and, while there is
-- none, the code to show. Both survive updates and restarts.
local auth = require("lib.auth")
local files = require("lib.files")
local net = require("lib.net")
local M = {}

local path
local saved = {}
local proof

local function prepare()
  local id = os.getComputerID()
  local key = auth.deriveKey(id, saved.code)
  proof = auth.proof(key, id)
  net.setKey("pending", key)
  return key
end

function M.load(base)
  path = fs.combine(base, "data", "key.tbl")
  saved = files.loadTable(path) or {}
  if saved.key then net.setKey("server", saved.key) end
  local pending = saved.code and prepare()
  function net.onPaired()
    saved, proof, pending = { key = pending }, nil, nil
    files.saveTable(path, saved)
  end
  -- Called when the server says that it does not know this device.
  function M.needCode()
    if saved.code then return end
    saved.code = auth.newCode()
    files.saveTable(path, saved)
    pending = prepare()
  end
end

function M.proof() return proof end

-- Decrypts a key that the server sent to this device.
function M.unwrap(wrapped, nonce)
  if not saved.key or type(wrapped) ~= "string" or not wrapped:find("^%x+$") or #wrapped ~= #saved.key
    or type(nonce) ~= "number" then return nil end
  return auth.wrap(saved.key, nonce, wrapped)
end

function M.code() return saved.code and auth.formatCode(saved.code) end

return M
