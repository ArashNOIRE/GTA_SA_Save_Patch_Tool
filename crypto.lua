-- crypto.lua
-- Pure Lua implementation of SHA-1 and HMAC-SHA1.
-- No external dependencies. Works on Lua 5.1, 5.2, 5.3, 5.4 and LuaJIT.
--
-- Public API (binary strings are raw 20-byte digests):
--   crypto.sha1(msg)              -> 20-byte binary string
--   crypto.sha1_hex(msg)          -> 40-char lowercase hex string
--   crypto.hmac_sha1(key, msg)    -> 20-byte binary string
--   crypto.hmac_sha1_hex(key,msg) -> 40-char lowercase hex string
--   crypto.tohex(str)             -> hex representation of any string
--   crypto.backend                -> description of the bitwise backend in use
--   crypto.create(mode)           -> new independent instance; mode is
--                                    "auto" (default), "native" or "pure".
--                                    Returns nil, err if the mode is unavailable.
--                                    Mainly useful for testing (see debug.lua).

local floor = math.floor
local char, byte, rep, format = string.char, string.byte, string.rep, string.format
local concat = table.concat

local M32 = 4294967296 -- 2^32

-- Powers of two as exact numbers (integers on Lua 5.3+, doubles elsewhere).
local P = { [0] = 1 }
for i = 1, 32 do P[i] = P[i - 1] * 2 end

-- ----------------------------------------------------------------------------
-- Bitwise backends
-- Every backend provides two functions working on unsigned 32-bit values
-- (numbers in the range 0 .. 2^32-1) and returning unsigned 32-bit values:
--   xor(a, b)  and  band(a, b)
-- ----------------------------------------------------------------------------

-- Native backend: Lua 5.3+ operators, or the 'bit' (LuaJIT) / 'bit32' library.
local function detect_native()
    -- Lua 5.3+: the operators are syntax, so they must be compiled via load().
    -- On Lua 5.1/5.2 this chunk fails to compile and we simply move on.
    local loadstr = loadstring or load
    if loadstr then
        local chunk = loadstr(
            "return function(a, b) return (a ~ b) & 0xFFFFFFFF end, " ..
            "function(a, b) return a & b & 0xFFFFFFFF end")
        if chunk then
            local ok, x, a = pcall(chunk)
            if ok and x and a then
                return x, a, "native operators (Lua 5.3+)"
            end
        end
    end

    local lib = rawget(_G, "bit") or rawget(_G, "bit32")
    if lib and lib.bxor and lib.band then
        local lxor, land = lib.bxor, lib.band
        -- LuaJIT's 'bit' returns SIGNED 32-bit values (e.g. -1 instead of
        -- 4294967295), so normalise with "% 2^32". bit32 is already unsigned,
        -- and the modulo is harmless there.
        return function(a, b) return lxor(a, b) % M32 end,
               function(a, b) return land(a, b) % M32 end,
               "bit library"
    end

    return nil
end

-- Pure arithmetic backend: XOR via a 256x256 byte lookup table.
local function build_pure()
    local T = {}
    for a = 0, 255 do
        for b = 0, 255 do
            local r, m, x, y = 0, 1, a, b
            for _ = 1, 8 do
                if x % 2 ~= y % 2 then r = r + m end
                x, y, m = floor(x / 2), floor(y / 2), m * 2
            end
            T[a * 256 + b] = r
        end
    end

    local function xor(a, b)
        local r = T[(a % 256) * 256 + (b % 256)]
        a, b = floor(a / 256), floor(b / 256)
        r = r + 256 * T[(a % 256) * 256 + (b % 256)]
        a, b = floor(a / 256), floor(b / 256)
        r = r + 65536 * T[(a % 256) * 256 + (b % 256)]
        a, b = floor(a / 256), floor(b / 256)
        r = r + 16777216 * T[(a % 256) * 256 + (b % 256)]
        return r
    end

    -- a + b = (a xor b) + 2 * (a and b)
    local function band(a, b)
        return floor((a + b - xor(a, b)) / 2)
    end

    return xor, band, "pure Lua arithmetic"
end

-- ----------------------------------------------------------------------------
-- Instance factory
-- ----------------------------------------------------------------------------
local function create(mode)
    mode = mode or "auto"
    local xor, band, name

    if mode ~= "pure" then
        xor, band, name = detect_native()
    end
    if not xor then
        if mode == "native" then
            return nil, "no native bitwise support available"
        end
        xor, band, name = build_pure()
    end

    -- Left-rotate a 32-bit unsigned integer by n bits (1 <= n <= 31).
    -- Split first so every intermediate value stays below 2^32; the naive
    -- "x * 2^n + floor(x / 2^(32-n))" exceeds 2^53 for large n and loses bits
    -- in double-precision arithmetic.
    local function rol(x, n)
        local p = P[32 - n]
        return (x % p) * P[n] + floor(x / p)
    end

    -- 32-bit unsigned integer -> 4-byte big-endian string.
    local function pack32(n)
        return char(floor(n / 16777216) % 256,
                    floor(n / 65536) % 256,
                    floor(n / 256) % 256,
                    n % 256)
    end

    local function tohex(s)
        return (s:gsub(".", function(c) return format("%02x", byte(c)) end))
    end

    local function sha1(msg)
        if type(msg) ~= "string" then
            error("sha1: expected a string, got " .. type(msg), 2)
        end

        local h0, h1, h2, h3, h4 =
            0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0

        -- Padding: 0x80, zeros up to 56 mod 64, then the message length in
        -- BITS as a 64-bit big-endian integer (high word first).
        local len = #msg
        msg = msg .. "\128"
                  .. rep("\0", (55 - len) % 64)
                  .. pack32(floor(len / 536870912))   -- high 32 bits of len*8
                  .. pack32((len * 8) % M32)          -- low 32 bits of len*8

        local w = {}
        for i = 1, #msg, 64 do
            -- Sixteen big-endian 32-bit words.
            for j = 0, 15 do
                local o = i + j * 4
                local b1, b2, b3, b4 = byte(msg, o, o + 3)
                w[j] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
            end
            -- Extend to eighty words.
            for j = 16, 79 do
                w[j] = rol(xor(xor(w[j - 3], w[j - 8]),
                               xor(w[j - 14], w[j - 16])), 1)
            end

            local a, b, c, d, e = h0, h1, h2, h3, h4

            for j = 0, 79 do
                local f, k
                if j < 20 then
                    -- Ch(b,c,d) = (b AND c) OR (NOT b AND d)
                    f = xor(d, band(b, xor(c, d)))
                    k = 0x5A827999
                elseif j < 40 then
                    -- Parity
                    f = xor(b, xor(c, d))
                    k = 0x6ED9EBA1
                elseif j < 60 then
                    -- Maj(b,c,d). Must use XOR/OR here, NOT addition: a sum of
                    -- the three AND terms carries into neighbouring bits.
                    f = xor(band(b, c), band(d, xor(b, c)))
                    k = 0x8F1BBCDC
                else
                    f = xor(b, xor(c, d))
                    k = 0xCA62C1D6
                end

                local temp = (rol(a, 5) + f + e + k + w[j]) % M32
                e, d, c, b, a = d, c, rol(b, 30), a, temp
            end

            h0 = (h0 + a) % M32
            h1 = (h1 + b) % M32
            h2 = (h2 + c) % M32
            h3 = (h3 + d) % M32
            h4 = (h4 + e) % M32
        end

        return pack32(h0) .. pack32(h1) .. pack32(h2) .. pack32(h3) .. pack32(h4)
    end

    local function hmac_sha1(key, message)
        if type(key) ~= "string" or type(message) ~= "string" then
            error("hmac_sha1: key and message must be strings", 2)
        end

        -- Keys longer than the 64-byte block size are hashed first (raw
        -- binary digest), shorter keys are right-padded with zeros.
        if #key > 64 then key = sha1(key) end
        key = key .. rep("\0", 64 - #key)

        local ipad, opad = {}, {}
        for i = 1, 64 do
            local k = byte(key, i)
            ipad[i] = char(xor(k, 0x36))
            opad[i] = char(xor(k, 0x5C))
        end

        -- Inner hash MUST stay binary (not hex) before the outer pass.
        return sha1(concat(opad) .. sha1(concat(ipad) .. message))
    end

    return {
        sha1          = sha1,
        sha1_hex      = function(msg) return tohex(sha1(msg)) end,
        hmac_sha1     = hmac_sha1,
        hmac_sha1_hex = function(key, msg) return tohex(hmac_sha1(key, msg)) end,
        tohex         = tohex,
        backend       = name,
        create        = nil, -- filled in on the default instance below
        _rol          = rol,  -- exposed for tests
        _xor          = xor,
        _band         = band,
    }
end

local M = create("auto")
M.create = create

return M
