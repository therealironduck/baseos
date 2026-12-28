-- SHA-1, used because Git identifies file contents with it. This detects damaged
-- or mixed-up files; it is not a protection against an attacker.
local band, bor, bxor, bnot, rol = bit32.band, bit32.bor, bit32.bxor, bit32.bnot, bit32.lrotate
local M = {}

local function be32(n)
  return string.char(band(bit32.rshift(n, 24), 255), band(bit32.rshift(n, 16), 255),
    band(bit32.rshift(n, 8), 255), band(n, 255))
end

function M.hex(message)
  local h0, h1, h2, h3, h4 = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0
  local length = #message
  message = message .. "\128" .. ("\0"):rep((55 - length) % 64)
    .. be32(math.floor(length / 0x20000000)) .. be32(length * 8 % 0x100000000)
  local w = {}
  for chunk = 1, #message, 64 do
    for i = 0, 15 do
      local a, b, c, d = message:byte(chunk + i * 4, chunk + i * 4 + 3)
      w[i] = a * 0x1000000 + b * 0x10000 + c * 0x100 + d
    end
    for i = 16, 79 do
      w[i] = rol(bxor(w[i - 3], w[i - 8], w[i - 14], w[i - 16]), 1)
    end
    local a, b, c, d, e = h0, h1, h2, h3, h4
    for i = 0, 79 do
      local f, k
      if i < 20 then f, k = bor(band(b, c), band(bnot(b), d)), 0x5A827999
      elseif i < 40 then f, k = bxor(b, c, d), 0x6ED9EBA1
      elseif i < 60 then f, k = bor(band(b, c), band(b, d), band(c, d)), 0x8F1BBCDC
      else f, k = bxor(b, c, d), 0xCA62C1D6 end
      local t = (rol(a, 5) + f + e + k + w[i]) % 0x100000000
      e, d, c, b, a = d, c, rol(b, 30), a, t
    end
    h0, h1, h2 = (h0 + a) % 0x100000000, (h1 + b) % 0x100000000, (h2 + c) % 0x100000000
    h3, h4 = (h3 + d) % 0x100000000, (h4 + e) % 0x100000000
  end
  return ("%08x%08x%08x%08x%08x"):format(h0, h1, h2, h3, h4)
end

-- The ID Git gives to a file with this content.
function M.gitBlob(data)
  return M.hex("blob " .. #data .. "\0" .. data)
end

return M
