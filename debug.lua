-- debug.lua
-- Self-test for crypto.lua (SHA-1 and HMAC-SHA1).
--
-- Usage:
--   lua debug.lua            run all tests
--   lua debug.lua --quick    skip the slow 1,000,000-byte test
--   lua debug.lua --bench    also print a rough speed benchmark
--
-- Exit code is 0 if everything passes, 1 otherwise.
-- Put this file in the same directory as crypto.lua.

local script_dir = (arg and arg[0] and arg[0]:match("^(.*[/\\])")) or ""
package.path = script_dir .. "?.lua;" .. package.path

local crypto = require("crypto")

local QUICK, BENCH = false, false
for _, a in ipairs(arg or {}) do
    if a == "--quick" then QUICK = true end
    if a == "--bench" then BENCH = true end
end

-- ----------------------------------------------------------------------------
-- Tiny test framework
-- ----------------------------------------------------------------------------
local passed, failed = 0, 0

local function check(label, got, expected)
    if got == expected then
        passed = passed + 1
    else
        failed = failed + 1
        print("  FAIL  " .. label)
        print("        expected: " .. tostring(expected))
        print("        got:      " .. tostring(got))
    end
end

local function hex(n) return string.format("%08x", n) end

-- ----------------------------------------------------------------------------
-- Test data
-- ----------------------------------------------------------------------------
local A = string.rep

-- SHA-1: { description, message, expected hex digest }
local sha1_vectors = {
    { "empty string",          "",    "da39a3ee5e6b4b0d3255bfef95601890afd80709" },
    { "\"abc\"",               "abc", "a9993e364706816aba3e25717850c26c9cd0d89d" },
    { "448-bit FIPS message",
      "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
      "84983e441c3bd26ebaae4aa1f95129e5e54670f1" },
    { "quick brown fox",
      "The quick brown fox jumps over the lazy dog",
      "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12" },
    { "quick brown cog",
      "The quick brown fox jumps over the lazy cog",
      "de9f2c7fd25e1b3afad3e85a0bd17d9b100db4b3" },
    -- Padding boundaries: 55 fits in one block, 56 forces a second block.
    { "'a' x 1",    A("a", 1),    "86f7e437faa5a7fce15d1ddcb9eaeaea377667b8" },
    { "'a' x 54",   A("a", 54),   "b05d71c64979cb95fa74a33cdb31a40d258ae02e" },
    { "'a' x 55",   A("a", 55),   "c1c8bbdc22796e28c0e15163d20899b65621d65a" },
    { "'a' x 56",   A("a", 56),   "c2db330f6083854c99d4b5bfb6e8f29f201be699" },
    { "'a' x 57",   A("a", 57),   "f08f24908d682555111be7ff6f004e78283d989a" },
    { "'a' x 63",   A("a", 63),   "03f09f5b158a7a8cdad920bddc29b81c18a551f5" },
    { "'a' x 64",   A("a", 64),   "0098ba824b5c16427bd7a1122a5a442a25ec644d" },
    { "'a' x 65",   A("a", 65),   "11655326c708d70319be2610e8a57d9a5b959d3b" },
    { "'a' x 119",  A("a", 119),  "ee971065aaa017e0632a8ca6c77bb3bf8b1dfc56" },
    { "'a' x 120",  A("a", 120),  "f34c1488385346a55709ba056ddd08280dd4c6d6" },
    { "'a' x 128",  A("a", 128),  "ad5b3fdbcb526778c2839d2f151ea753995e26a0" },
    { "'a' x 1000", A("a", 1000), "291e9a6c66994949b57ba5e650361e98fc36b1ba" },
}

-- HMAC-SHA1: { description, key, message, expected hex digest }
local hmac_vectors = {
    { "RFC 2202 #1 (20-byte key)",
      A(string.char(0x0B), 20), "Hi There",
      "b617318655057264e28bc0b6fb378c8ef146be00" },
    { "RFC 2202 #2 (short key)",
      "Jefe", "what do ya want for nothing?",
      "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79" },
    { "RFC 2202 #3 (binary data)",
      A(string.char(0xAA), 20), A(string.char(0xDD), 50),
      "125d7342b9ac11cd91a39af48aa17b4f63f175d3" },
    { "RFC 2202 #6 (80-byte key, hashed first)",
      A(string.char(0xAA), 80), "Test Using Larger Than Block-Size Key - Hash Key First",
      "aa4ae5e15272d00e95705637ce8a3b55ed402112" },
    { "RFC 2202 #7 (80-byte key, multi-block data)",
      A(string.char(0xAA), 80),
      "Test Using Larger Than Block-Size Key and Larger Than One Block-Size Data",
      "e8e99d0f45237d786d6bbaa7965c7808bbff1a91" },
    { "key 'key', quick brown fox",
      "key", "The quick brown fox jumps over the lazy dog",
      "de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9" },
    { "empty key, empty message", "", "",
      "fbdb1d1b18aa6c08324b7d64b71fb76370690e1d" },
    { "key of exactly 64 bytes",
      A("k", 64), A("x", 10),
      "e47d7914bdc1c72ded03a8c98cd9269868288cf3" },
    { "200-byte key, 300-byte message",
      A("k", 200), A("x", 300),
      "418d98366f85881fc5fc851162f97fde536aefa4" },
}

-- ----------------------------------------------------------------------------
-- Test groups
-- ----------------------------------------------------------------------------
local function test_primitives(c)
    local x, b, r = c._xor, c._band, c._rol

    check("xor(0xFFFFFFFF, 0)",          hex(x(0xFFFFFFFF, 0)),          "ffffffff")
    check("xor(0xFFFFFFFF, 0xFFFFFFFF)", hex(x(0xFFFFFFFF, 0xFFFFFFFF)), "00000000")
    check("xor(0x12345678, 0x0F0F0F0F)", hex(x(0x12345678, 0x0F0F0F0F)), "1d3b5977")
    check("xor(0xAAAAAAAA, 0x55555555)", hex(x(0xAAAAAAAA, 0x55555555)), "ffffffff")
    check("xor(0x80000000, 0x80000000)", hex(x(0x80000000, 0x80000000)), "00000000")

    check("and(0xFFFFFFFF, 0xFFFFFFFF)", hex(b(0xFFFFFFFF, 0xFFFFFFFF)), "ffffffff")
    check("and(0xF0F0F0F0, 0xFF00FF00)", hex(b(0xF0F0F0F0, 0xFF00FF00)), "f000f000")
    check("and(0x80000000, 0xFFFFFFFF)", hex(b(0x80000000, 0xFFFFFFFF)), "80000000")
    check("and(0x12345678, 0)",          hex(b(0x12345678, 0)),          "00000000")

    -- Rotations, including large shifts where double precision used to break.
    check("rol(0x80000001, 1)",  hex(r(0x80000001, 1)),  "00000003")
    check("rol(0x12345678, 5)",  hex(r(0x12345678, 5)),  "468acf02")
    check("rol(0xFFFFFFFF, 30)", hex(r(0xFFFFFFFF, 30)), "ffffffff")
    check("rol(0x12345678, 30)", hex(r(0x12345678, 30)), "048d159e")
    check("rol(0xDEADBEEF, 30)", hex(r(0xDEADBEEF, 30)), "f7ab6fbb")
    check("rol(0x00000001, 31)", hex(r(0x00000001, 31)), "80000000")
end

local function test_sha1(c)
    for _, v in ipairs(sha1_vectors) do
        check("sha1: " .. v[1], c.sha1_hex(v[2]), v[3])
    end

    check("sha1 returns 20 raw bytes", #c.sha1("abc"), 20)
    check("sha1 binary matches hex",
          c.tohex(c.sha1("abc")), c.sha1_hex("abc"))

    -- Every byte value must survive (binary-safe).
    local all = {}
    for i = 0, 255 do all[#all + 1] = string.char(i) end
    check("sha1: all 256 byte values",
          c.sha1_hex(table.concat(all)),
          "4916d6bdb7f78e6803698cab32d1586ea457dfc8")

    if not QUICK then
        local t = os.clock()
        check("sha1: 1,000,000 x 'a'",
              c.sha1_hex(A("a", 1000000)),
              "34aa973cd4c4daa4f61eeb2bdbad27316534016f")
        print(string.format("        (1 MB hashed in %.2fs)", os.clock() - t))
    end
end

local function test_hmac(c)
    for _, v in ipairs(hmac_vectors) do
        check("hmac: " .. v[1], c.hmac_sha1_hex(v[2], v[3]), v[4])
    end
    check("hmac returns 20 raw bytes", #c.hmac_sha1("k", "m"), 20)
end

local function test_errors(c)
    check("sha1(nil) raises an error",        pcall(c.sha1, nil),        false)
    check("sha1(123) raises an error",        pcall(c.sha1, 123),        false)
    check("hmac_sha1(nil, 'x') raises error", pcall(c.hmac_sha1, nil, "x"), false)
end

local function benchmark(c)
    local data = A("x", 200 * 1024) -- roughly a GTA:SA save file
    local t = os.clock()
    c.sha1(data)
    print(string.format("        bench: 200 KB in %.2fs", os.clock() - t))
end

-- ----------------------------------------------------------------------------
-- Run every available backend
-- ----------------------------------------------------------------------------
local function run_backend(label, c)
    local before = failed
    print(string.format("[%s] backend: %s", label, c.backend))
    test_primitives(c)
    test_sha1(c)
    test_hmac(c)
    test_errors(c)
    if BENCH then benchmark(c) end
    print(failed == before and "  OK" or "  FAILED")
    print()
end

print("Lua version: " .. _VERSION .. (rawget(_G, "jit") and (" / " .. jit.version) or ""))
print()

-- Default instance (what app.lua actually uses).
run_backend("default", crypto)

-- Pure-arithmetic backend, forced. This is the one that matters on plain
-- Lua 5.1/5.2 without 'bit', and it is tested even if a native backend exists.
local pure = crypto.create("pure")
if pure.backend ~= crypto.backend then
    run_backend("pure", pure)
end

-- Native backend, if it differs from the default one.
local native = crypto.create("native")
if native and native.backend ~= crypto.backend then
    run_backend("native", native)
end

print(string.format("Result: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
