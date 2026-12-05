local crypt = {}

local has_computer, computer = pcall(require, "computer")
local mask = 0xFFFFFFFF
local rounds = 512
local constants = {
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
  0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
  0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
  0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
  0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
}

local function rotate_right(value, count)
  return ((value >> count) | (value << (32 - count))) & mask
end

local function add(...)
  local value = 0
  for i = 1, select("#", ...) do
    value = value + select(i, ...)
  end
  return value & mask
end

local function sha256(message)
  local bit_length = #message * 8
  local padding = "\128"
  while (#message + #padding) % 64 ~= 56 do
    padding = padding .. "\0"
  end
  local length_bytes = {}
  for shift = 56, 0, -8 do
    length_bytes[#length_bytes + 1] = string.char((bit_length >> shift) & 0xFF)
  end
  message = message .. padding .. table.concat(length_bytes)

  local hash = {
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
  }

  for offset = 1, #message, 64 do
    local words = {}
    for i = 0, 15 do
      local a, b, c, d = message:byte(offset + i * 4, offset + i * 4 + 3)
      words[i + 1] = ((a << 24) | (b << 16) | (c << 8) | d) & mask
    end
    for i = 17, 64 do
      local x = words[i - 15]
      local y = words[i - 2]
      local sigma0 = rotate_right(x, 7) ~ rotate_right(x, 18) ~ (x >> 3)
      local sigma1 = rotate_right(y, 17) ~ rotate_right(y, 19) ~ (y >> 10)
      words[i] = add(words[i - 16], sigma0, words[i - 7], sigma1)
    end

    local a, b, c, d = table.unpack(hash, 1, 4)
    local e, f, g, h = table.unpack(hash, 5, 8)
    for i = 1, 64 do
      local sum1 = rotate_right(e, 6) ~ rotate_right(e, 11) ~ rotate_right(e, 25)
      local choice = (e & f) ~ ((~e) & g)
      local temp1 = add(h, sum1, choice, constants[i], words[i])
      local sum0 = rotate_right(a, 2) ~ rotate_right(a, 13) ~ rotate_right(a, 22)
      local majority = (a & b) ~ (a & c) ~ (b & c)
      local temp2 = add(sum0, majority)
      h, g, f, e = g, f, e, add(d, temp1)
      d, c, b, a = c, b, a, add(temp1, temp2)
    end

    hash[1] = add(hash[1], a)
    hash[2] = add(hash[2], b)
    hash[3] = add(hash[3], c)
    hash[4] = add(hash[4], d)
    hash[5] = add(hash[5], e)
    hash[6] = add(hash[6], f)
    hash[7] = add(hash[7], g)
    hash[8] = add(hash[8], h)
  end

  local result = {}
  for i = 1, 8 do
    result[i] = string.format("%08x", hash[i])
  end
  return table.concat(result)
end

local function to_hex(value)
  return (value:gsub(".", function(char)
    return string.format("%02x", char:byte())
  end))
end

local function from_hex(value)
  if #value % 2 ~= 0 or value:find("[^%x]") then
    return nil
  end
  return (value:gsub("..", function(pair)
    return string.char(tonumber(pair, 16))
  end))
end

local salt_counter = 0
local function generate_salt()
  salt_counter = salt_counter + 1
  local random_bytes = {}
  for i = 1, 16 do
    random_bytes[i] = string.char(math.random(0, 255))
  end
  local uptime = 0
  local loaded, computer = pcall(require, "computer")
  if loaded and type(computer.uptime) == "function" then
    uptime = computer.uptime()
  end
  local entropy = table.concat(random_bytes) .. tostring(os.clock()) .. tostring(uptime) .. tostring(salt_counter)
  return from_hex(sha256(entropy):sub(1, 32))
end

local function password_digest(password, salt, count)
  local digest = sha256(salt .. "\0" .. password)
  for iteration = 2, count do
    digest = sha256(digest .. salt .. password)
    if iteration % 8 == 0 and has_computer and type(computer.pullSignal) == "function" then
      computer.pullSignal(0)
    end
  end
  return digest
end

local function constant_time_equal(left, right)
  if #left ~= #right then
    return false
  end
  local difference = 0
  for i = 1, #left do
    difference = difference | (left:byte(i) ~ right:byte(i))
  end
  return difference == 0
end

function crypt.hashPassword(password)
  assert(type(password) == "string", "password must be a string")
  local salt = generate_salt()
  return string.format("sha256$%d$%s$%s", rounds, to_hex(salt), password_digest(password, salt, rounds))
end

function crypt.isPasswordHash(value)
  return type(value) == "string" and value:match("^sha256%$") ~= nil
end

function crypt.verifyPassword(stored, password)
  if type(stored) ~= "string" or type(password) ~= "string" then
    return false
  end
  local count, salt_hex, digest = stored:match("^sha256%$(%d+)%$([%x]+)%$([%x]+)$")
  if not count then
    return false
  end
  count = tonumber(count)
  local salt = from_hex(salt_hex)
  if not count or count < 1 or count > 10000 or not salt or #digest ~= 64 then
    return false
  end
  return constant_time_equal(password_digest(password, salt, count), digest:lower())
end

local function convert(char, distance, inverse)
  return string.char((string.byte(char) - 32 + (inverse and -distance or distance)) % 95 + 32)
end

local function string2key(value)
  local key = {}
  for i = 1, #value do
    key[i] = value:byte(i)
  end
  while #key < 5 do
    key[#key + 1] = 100
  end
  return key
end

local function legacy_decrypt(value, password)
  local key = string2key(password)
  local plain = {}
  for i = 1, #value - key[#key] do
    local position = i % 4
    plain[i] = convert(value:sub(i, i), key[position + 1], true)
  end
  return table.concat(plain)
end

function crypt.verifyLegacyPassword(stored, password)
  if type(stored) ~= "string" or type(password) ~= "string" then
    return false
  end
  return legacy_decrypt(stored, password) == password
end

return crypt
