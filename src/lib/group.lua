-- The key that the storage computer and all farms of a base share, so they can talk to each
-- other while the server is down. The server hands it out, encrypted for every device.
local auth = require("lib.auth")
local files = require("lib.files")
local net = require("lib.net")
local pairing = require("lib.pairing")
local M = {}

local path, saved, id

local function use(new)
  saved = new
  id = new and auth.groupId(new.from, new.key) or ""
  net.setGroupKey(new and new.key)
end

function M.load(base)
  path = fs.combine(base, "data", "stock.tbl")
  use(files.loadTable(path))
end

-- Tells the server which key this device has. Empty without one.
function M.id() return id or "" end

-- The computer that reads the stock, or nil if there is none.
function M.provider() return saved and saved.from end

-- Takes what the server sent because this device has no key or an old one.
function M.receive(offer)
  if offer.none then
    if saved then use(nil) fs.delete(path) end
  else
    local key = pairing.unwrap(offer.key, offer.nonce)
    if not key or type(offer.from) ~= "number" then return end
    use({ from = offer.from, key = key })
    files.saveTable(path, saved)
  end
  os.queueEvent("baseos_group")
end

return M
