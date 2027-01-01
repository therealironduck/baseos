-- SHA-256 and HMAC, used to sign messages.
local band, bxor, bnot = bit32.band, bit32.bxor, bit32.bnot
local ror, shr = bit32.rrotate, bit32.rshift
local M = {}

local K, INITIAL = {}, {}
do
  -- The constants are the fractional parts of the roots of the first 64 primes.
  local function fraction(x) return math.floor((x % 1) * 0x100000000) end
  local count, n = 0, 2
  while count < 64 do
    local prime = true
    for divisor = 2, math.floor(math.sqrt(n)) do
      if n % divisor == 0 then prime = false break end
    end
    if prime then
      count = count + 1
      if count <= 8 then INITIAL[count] = fraction(math.sqrt(n)) end
      -- One Newton step makes the cube root exact enough for all 32 bits.
      local root = n ^ (1 / 3)
      root = root - (root * root * root - n) / (3 * root * root)
      K[count] = fraction(root)
    end
    n = n + 1
  end
end

-- Mixes the 16 words in w[1..16] into a state and returns the new state.
local function compress(state, w)
  for i = 17, 64 do
    local x, y = w[i - 15], w[i - 2]
    w[i] = (w[i - 16] + bxor(ror(x, 7), ror(x, 18), shr(x, 3)) + w[i - 7]
      + bxor(ror(y, 17), ror(y, 19), shr(y, 10))) % 0x100000000
  end
  local a, b, c, d, e, f, g, h = table.unpack(state, 1, 8)
  for i = 1, 64 do
    local t = h + bxor(ror(e, 6), ror(e, 11), ror(e, 25)) + bxor(band(e, f), band(bnot(e), g)) + K[i] + w[i]
    local u = bxor(ror(a, 2), ror(a, 13), ror(a, 22)) + bxor(band(a, b), band(a, c), band(b, c))
    h, g, f, e, d, c, b, a = g, f, e, (d + t) % 0x100000000, c, b, a, (t + u) % 0x100000000
  end
  return {
    (state[1] + a) % 0x100000000, (state[2] + b) % 0x100000000,
    (state[3] + c) % 0x100000000, (state[4] + d) % 0x100000000,
    (state[5] + e) % 0x100000000, (state[6] + f) % 0x100000000,
    (state[7] + g) % 0x100000000, (state[8] + h) % 0x100000000,
  }
end

-- `before` is the number of bytes that already went into the state.
local function absorb(state, message, before)
  local bits = (before + #message) * 8
  message = message .. "\128" .. ("\0"):rep((55 - #message) % 64 + 4)
  local w, length = {}, #message + 4
  for chunk = 1, length, 64 do
    local last = chunk + 64 > length
    for i = 1, last and 15 or 16 do
      local at = chunk + i * 4 - 4
      local a, b, c, d = message:byte(at, at + 3)
      w[i] = a * 0x1000000 + b * 0x10000 + c * 0x100 + d
    end
    if last then w[16] = bits end -- messages here stay far below 512 MB
    state = compress(state, w)
  end
  return state
end

local function hex(state) return ("%08x"):rep(8):format(table.unpack(state, 1, 8)) end

function M.hex(message) return hex(absorb(INITIAL, message, 0)) end

-- Returns a function that calculates the HMAC of a message. The key's share of the
-- work is done only once, which matters for the many short messages.
function M.hmac(key)
  if #key > 64 then error("key is too long", 2) end
  key = key .. ("\0"):rep(64 - #key)
  local function start(pad)
    local w = {}
    for i = 1, 16 do
      local a, b, c, d = key:byte(i * 4 - 3, i * 4)
      w[i] = bxor(a * 0x1000000 + b * 0x10000 + c * 0x100 + d, pad)
    end
    return compress(INITIAL, w)
  end
  local inner, outer = start(0x36363636), start(0x5C5C5C5C)
  return function(message)
    local w = absorb(inner, message, 64)
    w[9] = 0x80000000
    for i = 10, 15 do w[i] = 0 end
    w[16] = (64 + 32) * 8
    return hex(compress(outer, w))
  end
end

return M
