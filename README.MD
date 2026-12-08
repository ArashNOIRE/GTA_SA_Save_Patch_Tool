# GTA San Andreas Save Patch Tool

A lightweight, modular Lua-based tool for modifying GTA San Andreas save files across multiple platforms (PC, PS2, and Xbox).

This tool allows toggling censorship-related flags inside save files, fixes internal game checksums, and automatically re-signs Xbox digital signatures without needing external cryptographic applications.

---

## ⚙️ Features

- **Toggle Censorship State:** Switch between censored (C) and uncensored (UC) save states.
- **Auto-Detect:** Automatically read and toggle the current state using the `auto` mode.
- **Multi-Platform Core:** Unified engine that handles offset shifts dynamically.
- **Internal Checksum Recalculation:** Automatically recalculates the game's internal 32-bit checksum to prevent "Corrupted Save File" errors.
- **Automated Xbox Resigning:** Built-in cryptographic module that automatically calculates and overwrites the mandatory 20-byte original Xbox security header using `HMAC-SHA1` (eliminating the need for third-party tools like XSavSig). See the [Xbox status note](#-supported-versions) below.
- **Verified Hashing:** The bundled SHA-1 and HMAC-SHA1 implementation is tested against the official FIPS and RFC 2202 test vectors on Lua 5.1, 5.3, 5.4 and LuaJIT.
- **Structure Validation:** Strict verification of version IDs, "BLOCK" headers, file size and the flag value itself. The tool refuses to patch anything that does not match a known layout.
- **Safe by Default:** Refuses to write to the same path as the input file, and reports problems with a clear error message and a non-zero exit code.

---

## 📦 Supported Versions

- **GTA San Andreas PC 1.0** (Retail / Hoodlum)
- **GTA San Andreas PS2 1.03** (Original Black Label / AO-rated version)
- **GTA San Andreas Original Xbox v1** (Original release, with auto-signing)

> 🧪 **Xbox status:** The signing logic is built from community documentation, and the underlying HMAC-SHA1 is fully tested. However, the complete Xbox workflow has **not yet been verified on real hardware, an emulator, or against a known signed save**. If you own an Xbox copy and can test it, please see [Help Wanted](#-help-wanted-xbox-testing).

> ⚠️ **Incompatibility Warning:** Other versions (such as Xbox Rev1, PC v1.1/v2.0, PS2 v2.01/3.00, HD Remasters, or the Definitive Edition) are NOT supported due to fundamental structural changes in their save formats and global variable allocations.

---

## 🚀 Usage

Run the main orchestration script via the terminal by passing the operational mode, input path, and output path:

```bash
lua app.lua [mode] [input_file] [output_file]
```

The output path must be different from the input path. If the save is already in the requested state, no output file is written.

## Modes

- `c` → Force censored state (Enable censorship / Lock Hot Coffee content)
- `uc` → Force uncensored state (Disable censorship / Unlock Hot Coffee content)
- `auto` → Dynamically toggle the current state based on current file flags

---

## 🧪 Testing

The cryptographic module ships with a self-test. Run it with any supported interpreter:

```bash
lua debug.lua            # run all tests
lua debug.lua --quick    # skip the slow 1,000,000-byte test
lua debug.lua --bench    # also print a rough speed benchmark
```

The test suite checks SHA-1 and HMAC-SHA1 against known vectors (including padding boundaries, binary data and long keys) on every bitwise backend available on your interpreter. It exits with code `0` if everything passes and `1` otherwise.

---

## 🛠 Project Structure & Requirements

- Lua 5.1, 5.2, 5.3, 5.4 or LuaJIT
- No external dependencies (the bundled crypto module is pure Lua)

## File Architecture

- `app.lua` — The primary controller file handling argument parsing, platform detection, block-offset management, and flag toggling.
- `crypto.lua` — A standalone pure Lua implementation of SHA-1 and HMAC-SHA1. It automatically uses native bitwise operators (Lua 5.3+) or the `bit`/`bit32` libraries when available, and falls back to pure arithmetic otherwise.
- `debug.lua` — Self-test suite for `crypto.lua`.
- `Docs.md` — Reverse-engineering notes: save offsets, checksum and Xbox signing.

**Note:** Ensure `crypto.lua` resides in the same directory as `app.lua` so it can be resolved via `require("crypto")`.

---

## 🙋 Help Wanted: Xbox Testing

The Xbox signing path needs verification by someone with access to an original Xbox or an emulator such as xemu. If you can help, please open an issue with:

- whether the patched save was accepted by the game, and
- if you have an untouched signed save, whether re-signing it without changes reproduces the original signature byte for byte.

Any result, positive or negative, is useful.

---

## ⚠️ Warnings & Safety

1. Always backup your original save data before executing the tool.
2. This utility directly overrides raw binary contexts; incorrect parameters or modified headers can lead to data unreadability.
3. Use at your own risk.

---

## 🤖 AI Assistance Disclosure

The idea, architecture and core logic of this tool (save parsing, platform
detection, offset handling, flag toggling, checksum and Xbox re-signing flow)
were written by me.

AI (Claude) was used for:

- **Comments and documentation** (code comments, `Docs.md`, README wording).
- **Fixing `crypto.lua`.** My original SHA-1 / HMAC-SHA1 was a direct
  translation of the algorithm from Wikipedia into Lua, and it had several
  bugs caused by C/Lua differences: `Maj` computed with addition instead of
  XOR, precision loss in 32-bit rotation, signed/unsigned handling on LuaJIT,
  and a bitwise fallback that ignored extra arguments.

All fixes are covered by the test suite in `debug.lua` (standard SHA-1 and
RFC 2202 HMAC-SHA1 vectors) on every bitwise backend.

---

## Acknowledgements

This project would not have been possible without the work of many members of the GTA modding and reverse-engineering community.

**Special thanks to:**

- *gothi* — Research on the GTA San Andreas censorship flag and GTACensorRemover.
- *GTA Modding Wiki contributors* — Comprehensive documentation of save structures, byte boundaries, and hashing guidelines.
- *Junior_Djjr* — CLEO runtime implementation demonstrating scripts mapping to `$GF_Censore_Flag`.
- *Sanny Builder Team* — Script disassembly/decompilation suites and symbol databases.
- *OrionSR* — Detailed layout documentation of official global variable structures.
- *XSavSig Developers / Database Maintainers* — For cataloging the Xbox SigKey registries which allowed bypassing external dependency pipelines.

## 📜 License

This project is provided as-is for educational, preservation, and modding research purposes.
