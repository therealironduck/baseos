-- Pairing codes, keys and signatures. No networking and no files in here.
--
-- A device shows a random code, which the admin types on the server. Both sides derive
-- the same key from it, so neither the code nor the key is ever sent.
local sha256 = require("lib.sha256")
local M = {}

local ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ" -- without 0, 1, I, L and O
local CODE_LENGTH = 8
local STRETCH = 500 -- makes trying out all codes slower
local LONG = 1024
local MAX_DEPTH = 10

-- A random key.
function M.newKey()
  local seed = { os.epoch("utc"), os.clock(), os.getComputerID(), tostring({}) }
  for _ = 1, 8 do seed[#seed + 1] = math.random(0, 2 ^ 31 - 2) end
  return sha256.hex(table.concat(seed, " "))
end

function M.newCode()
  local hash, code = M.newKey(), {}
  for i = 1, CODE_LENGTH do
    local index = tonumber(hash:sub(i * 4 - 3, i * 4), 16) % #ALPHABET + 1
    code[i] = ALPHABET:sub(index, index)
  end
  return table.concat(code)
end

function M.formatCode(code) return code:sub(1, 4) .. "-" .. code:sub(5) end

-- Accepts a code the way people type it. Returns nil if it cannot be one.
function M.parseCode(text)
  local code = tostring(text):upper():gsub("[%s%-]", "")
  if #code ~= CODE_LENGTH or code:find("[^" .. ALPHABET .. "]") then return nil end
  return code
end

function M.deriveKey(id, code)
  local mac = sha256.hmac(("baseos %d %s"):format(id, code))
  local key = ""
  for _ = 1, STRETCH do key = mac(key) end
  return key
end

-- What to store instead of a password. `salt` is any random key.
function M.hashPassword(salt, password)
  local mac = sha256.hmac(salt)
  local hash = mac(password)
  for _ = 1, STRETCH do hash = mac(hash) end
  return hash
end

-- The hashes of long texts are remembered, because the server sends the same pieces of
-- a release to every device.
local digests, digestCount = {}, 0
local function digest(text)
  local found = digests[text]
  if not found then
    if digestCount >= 16 then digests, digestCount = {}, 0 end
    found = sha256.hex(text)
    digests[text], digestCount = found, digestCount + 1
  end
  return found
end

-- Turns a value into text that is the same on every computer.
local function encode(value, depth)
  local kind = type(value)
  if kind == "string" then
    if #value > LONG then return "h" .. digest(value) end
    return "s" .. #value .. ":" .. value
  elseif kind == "number" then return ("n%.14g;"):format(value)
  elseif kind == "boolean" then return value and "T" or "F"
  elseif kind ~= "table" or depth > MAX_DEPTH then error("cannot sign this message", 0) end
  local parts = {}
  for key, item in pairs(value) do
    parts[#parts + 1] = encode(key, depth + 1) .. encode(item, depth + 1)
  end
  table.sort(parts)
  return "{" .. table.concat(parts) .. "}"
end

-- Returns a function that calculates the signature of a message, ignoring its `mac`.
function M.signer(key)
  local mac = sha256.hmac(key)
  return function(message)
    local rest = {}
    for name, value in pairs(message) do if name ~= "mac" then rest[name] = value end end
    return mac(encode(rest, 0))
  end
end

-- Encrypts a key for the owner of another one, or decrypts it again. `nonce` must never be
-- used twice with the same `key`.
function M.wrap(key, nonce, secret)
  local pad = sha256.hmac(key)(("wrap %.0f"):format(nonce))
  return (secret:gsub("()(%x)", function(at, digit)
    return ("%x"):format(bit32.bxor(tonumber(digit, 16), tonumber(pad:sub(at, at), 16)))
  end))
end

-- Tells keys shared by several devices apart without revealing them.
function M.groupId(from, key) return from .. ":" .. sha256.hmac(key)("id"):sub(1, 8) end

-- Lets the server check a typed code before it accepts it.
function M.proof(key, id) return sha256.hmac(key)("pairing " .. id) end

return M
