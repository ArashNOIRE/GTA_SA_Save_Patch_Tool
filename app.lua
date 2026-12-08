-- app.lua
-- Main orchestration tool for patching GTA San Andreas save files.
-- Supports PC 1.0, PS2 1.03, and automatically signs Original Xbox v1 saves.

-- Import the cryptographic module for Xbox HMAC-SHA1 signing
local crypto = require("crypto")

-- Lua 5.1 / LuaJIT expose unpack as a global, 5.2+ as table.unpack
local unpack = table.unpack or unpack

-- Number of bytes converted at once. Passing a whole save (~200 KB) to
-- string.byte / string.char / unpack in one call overflows the stack on
-- Lua 5.1 and LuaJIT, so large buffers are always processed in slices.
local CHUNK = 4096

-- Capture command-line execution arguments
local mode, inputFile, outputFile = arg[1], arg[2], arg[3]

-- Prints an error message to stderr and exits with a failure code
local function fail(message)
    io.stderr:write("Error: " .. message .. "\n")
    os.exit(1)
end

-- Validate terminal parameters and present instructions if requirements aren't met
if not inputFile or
   (mode ~= "c" and
    mode ~= "uc" and
    mode ~= "auto" and
    mode ~= "status") or
   (mode ~= "status" and not outputFile) then

    print("GTA SA Save Patch Tool")

    print([[
Usage:

  lua app.lua c input.b output.b
  lua app.lua uc input.b output.b
  lua app.lua auto input.b output.b
  lua app.lua status input.b
]])

    os.exit(1)
end

-- Never let the output overwrite the input: the original save must stay intact
if inputFile == outputFile then
    fail("Input and output paths are identical. Choose a different output file so your original save is not overwritten.")
end

-- Reads an entire binary file into a 1-indexed Lua byte array table
local function loadFile(path)
    local f = io.open(path, "rb")
    if not f then fail("Cannot open: " .. path) end
    local data = f:read("*all")
    f:close()

    local bytes, n = {}, 0
    for i = 1, #data, CHUNK do
        local chunk = { data:byte(i, math.min(i + CHUNK - 1, #data)) }
        for j = 1, #chunk do bytes[n + j] = chunk[j] end
        n = n + #chunk
    end
    return bytes
end

-- Writes a 1-indexed Lua byte array table back to disk as a binary stream
local function saveFile(path, bytes)
    local f = io.open(path, "wb")
    if not f then fail("Cannot open file for writing: " .. path) end
    for i = 1, #bytes, CHUNK do
        local ok, err = f:write(string.char(unpack(bytes, i, math.min(i + CHUNK - 1, #bytes))))
        if not ok then
            f:close()
            fail("Write failed: " .. tostring(err))
        end
    end
    f:close()
end

-- Calculates the 32-bit unsigned checksum of the save payload data
local function calculateChecksum(bytes, config, baseOffset)
    local sum = 0
    -- Compute sum strictly over the configured block size, honoring the base offset
    for i = baseOffset + 1, baseOffset + config.csSize do
        sum = (sum + bytes[i]) % 0x100000000 -- Mimic 32-bit integer overflow wrapping
    end
    return sum
end

-- Overwrites the 4-byte little-endian checksum entry at the end of the save block
local function writeChecksum(bytes, config, baseOffset)
    local sum = calculateChecksum(bytes, config, baseOffset)
    local csIndex = baseOffset + config.csSize + 1

    -- Deconstruct the 32-bit summation value into 4 distinct little-endian bytes
    bytes[csIndex]     = sum % 256
    bytes[csIndex + 1] = math.floor(sum / 256) % 256
    bytes[csIndex + 2] = math.floor(sum / 65536) % 256
    bytes[csIndex + 3] = math.floor(sum / 16777216) % 256
end

-- Computes the 20-byte Xbox HMAC-SHA1 signature (as a raw string) over bytes[21..end]
local function computeXboxSignature(bytes)
    local parts = {}
    for i = 21, #bytes, CHUNK do
        parts[#parts + 1] = string.char(unpack(bytes, i, math.min(i + CHUNK - 1, #bytes)))
    end
    local message = table.concat(parts)

    local hexKey = "E3455E30DB1AEDC5A5CC787CDE5DAACE"
    local keyBuffer = {}
    for i = 1, #hexKey, 2 do
        table.insert(keyBuffer, string.char(tonumber(hexKey:sub(i, i + 1), 16)))
    end
    local key = table.concat(keyBuffer)

    return crypto.hmac_sha1(key, message)
end

-- Reads the stored little-endian 32-bit checksum
local function readStoredChecksum(bytes, config, baseOffset)
    local i = baseOffset + config.csSize + 1
    return bytes[i]
        + bytes[i + 1] * 256
        + bytes[i + 2] * 65536
        + bytes[i + 3] * 16777216
end

-- Will show an Report from the input file
local function showStatus(bytes, platform, flag, baseOffset)

    local status = "Unknown"
    if flag == 0x00 then
        status = "Uncensored"
    elseif flag == 0x01 then
        status = "Censored"
    end

    -- Checksum validation
    local stored   = readStoredChecksum(bytes, platform, baseOffset)
    local computed = calculateChecksum(bytes, platform, baseOffset)
    local checksumText = (stored == computed) and "Valid" or "INVALID"

    -- Signature validation (Xbox only)
    local signatureText = "N/A (not an Xbox save)"
    if baseOffset == 20 then
        local expected = computeXboxSignature(bytes)
        local actual = string.char(unpack(bytes, 1, 20))
        signatureText = (expected == actual) and "Valid" or "INVALID"
    end

    print("")
    print("GTA SA Save Status")
    print("-------------------------")
    print("Platform: " .. platform.name)
    print("Censorship: " .. status)
    print("File Size: " .. #bytes .. " bytes")
    print(string.format("Checksum: %s (stored: 0x%08X, computed: 0x%08X)",
        checksumText, stored, computed))
    print("Signature: " .. signatureText)
    print("-------------------------")
end

-- Recalculates and signs the 20-byte Xbox dashboard integrity block
local function resignXboxSignature(bytes)
    local signature = computeXboxSignature(bytes)
    for i = 1, 20 do
        bytes[i] = signature:byte(i)
    end
    print("🔒 Xbox 20-byte digital signature successfully recalculated!")
end

-- Execute processing sequence
local bytes = loadFile(inputFile)

-- 1. Scan for the structural "BLOCK" magic sequence to establish file alignment
if #bytes < 25 then
    fail("File is too small to be a GTA San Andreas save (" .. #bytes .. " bytes).")
end

local baseOffset = 0
if string.char(bytes[1], bytes[2], bytes[3], bytes[4], bytes[5]) == "BLOCK" then
    baseOffset = 0 -- Standard alignment (PC/PS2)
elseif string.char(bytes[21], bytes[22], bytes[23], bytes[24], bytes[25]) == "BLOCK" then
    baseOffset = 20 -- Xbox signature alignment shift
else
    fail("Invalid save file: 'BLOCK' magic number not found.")
end

-- 2. Extract the unique 4-byte Version Identification Signature
if #bytes < baseOffset + 9 then
    fail("Save file header is truncated.")
end

local versionId = string.format("%02X %02X %02X %02X",
    bytes[baseOffset + 6], bytes[baseOffset + 7], bytes[baseOffset + 8], bytes[baseOffset + 9]
)

-- 3. Match against the system offsets registry
-- flagOffset: absolute, zero-based offset of the censorship flag byte
-- csSize:     number of bytes (counted from BLOCK) covered by the checksum
local SUPPORTED_PLATFORMS = {
    ["0:75 81 DA 35"]  = { name = "PC 1.0",   flagOffset = 0x1452, csSize = 0x317FC },
    ["0:4C DC 1D 64"]  = { name = "PS2 1.03", flagOffset = 0x1462, csSize = 0x317FC },
    ["20:4C DC 1D 64"] = { name = "Xbox v1",  flagOffset = 0x148E, csSize = 0x317FC }
}

local configKey = baseOffset .. ":" .. versionId
local currentPlatform = SUPPORTED_PLATFORMS[configKey]

if not currentPlatform then
    fail(string.format("Unsupported save or version. ID: %s", versionId))
end

-- The file must be long enough to contain the whole checksummed block plus the checksum itself
local requiredSize = baseOffset + currentPlatform.csSize + 4
if #bytes < requiredSize then
    fail(string.format("Save file is truncated: expected at least %d bytes, found %d.", requiredSize, #bytes))
end

-- Flag byte semantics (confirmed in-game): 0x01 = censored, 0x00 = uncensored
local FLAG_UNCENSORED, FLAG_CENSORED = 0x00, 0x01

-- Read the initial status of the censorship flag variable
local OFF_FLAG = currentPlatform.flagOffset + 1
local flag = bytes[OFF_FLAG]

-- The flag is expected to be a plain boolean; anything else means the layout is not what we think
if flag ~= FLAG_UNCENSORED and flag ~= FLAG_CENSORED then
    fail(string.format("Unexpected flag value 0x%02X at offset 0x%X (expected 0x00 or 0x01). Refusing to patch.",
        flag, currentPlatform.flagOffset))
end

-- 4. Apply State Toggle Constraints or Show the status of the save file
if mode == "status" then
    showStatus(bytes, currentPlatform, flag, baseOffset)
    return
end

local target = mode
if mode == "auto" then
    target = (flag == FLAG_CENSORED) and "uc" or "c"
end

local changed = false
if target == "uc" and flag == FLAG_CENSORED then
    print("Detected Platform: " .. currentPlatform.name)
    bytes[OFF_FLAG] = FLAG_UNCENSORED
    changed = true
elseif target == "c" and flag == FLAG_UNCENSORED then
    print("Detected Platform: " .. currentPlatform.name)
    bytes[OFF_FLAG] = FLAG_CENSORED
    changed = true
end

-- Exit immediately if the file is already in the targeted configuration state
if not changed then
    print("Save is already in target state. No patch needed (no output file written).")
    return
end

-- Fix the internal GTA standard 32-bit checksum
writeChecksum(bytes, currentPlatform, baseOffset)

-- If processing an Xbox layout structure, intercept and calculate the HMAC security wrapper
-- (must run after the checksum update, because the signature covers the checksum bytes)
if baseOffset == 20 then
    resignXboxSignature(bytes)
end

-- Write modifications to disk
saveFile(outputFile, bytes)
print("Done -> " .. outputFile)
