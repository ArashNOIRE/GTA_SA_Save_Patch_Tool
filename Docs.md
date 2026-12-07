# Reverse Engineering the GTA San Andreas Hot Coffee Save Flag

## Executive Summary

This investigation identified the save offsets that control the censorship flag across PC, PS2, and Original Xbox releases, documented the checksum validation mechanism, and implemented Xbox HMAC-SHA1 re-signing in pure Lua.

The PC and PS2 paths and the hashing primitives are covered below. **The complete Xbox workflow (signature accepted by a real console or emulator) has not yet been verified.** See [Verification Status](#verification-status).

> Throughout this document, "Hot Coffee" refers to the hidden girlfriend minigame (GFSEX).

> **PS2 Version Naming Convention**
>
> The PlayStation 2 release of GTA San Andreas exists in multiple revisions. For clarity, this document uses the simplified naming:
>
> - **PS2 v1** → Original release containing the Hot Coffee content (`1.03` internal version).
> - **PS2 v2** → Later re-release with the Hot Coffee content removed (`3.00` internal version).
>
> A regional **2.01** revision also exists in Europe. However, it belongs to the same censorship-disabled branch as PS2 v2 and is not relevant to this analysis.

> **Offset notation**
>
> Unless stated otherwise, offsets are **absolute, zero-based positions from the start of the file**. Where a value is relative to the `BLOCK` magic string, it is called "relative to `BLOCK`".

---

## Chronological Discovery Timeline

### Phase 1: Structural Analysis & The Checksum Core

Initial research focused on analyzing the basic layout of uncompressed game saves. Using documentation from the **GTA Modding Wiki**, we established that valid saves contain a mandatory 5-byte magic string: `BLOCK`.

To isolate the censorship parameters, binary diff-testing was conducted on raw save files manipulated by **gothi's legacy GTACensorRemover** utility. The differential testing revealed exactly two modified offset regions:

1. `0x1462`
2. `0x317FC`

> **The Checksum Resolution**
>
> Cross-referencing data with structural specifications confirmed that `0x317FC` is not a flag. Instead, it is the position of the trailing **4-byte block checksum** used by the engine to validate file integrity. The checksum is the sum of all bytes from the start of the `BLOCK` data up to (not including) the checksum itself, taken modulo 2³² and stored little-endian. Modifying any value without updating it causes an immediate `Corrupted Save File` error at runtime.

### Phase 2: The 0x00EE Regional Violence Distraction

During early literature reviews within community forums, offset `0x00EE` was frequently cited as a censorship handler. Deep-dive testing revealed this was an entirely different system altogether:

- **Function:** It controls regional violence parameters (e.g., setting it to `0` disables headshot dismemberment and stops killed pedestrians from dropping money).
- **Behavior:** It is dynamically bound to language configurations. If the active game language is set to English, this flag is automatically forced to `1`.
- **Conclusion:** This offset has no structural relationship with the girlfriend minigame assets, focusing our research back onto the `0x1462` block.

### Phase 3: Script-Level Variable Mapping

To observe how the game evaluates the raw byte at runtime, we decompiled a custom CLEO-based Hot Coffee enabler authored by **Junior_Djjr**. The script exposed a continuous memory override targeting:

***Global Variable 1219***

Investigating compiler symbol mappings across separate **Sanny Builder** databases exposed a major terminology split:

- **GTA SA (v1.0 - SBL Database):** Defined as `$iCensoredVersion`.
- **GTA SA (PS2 v1.0 Database):** Defined as `$GF_Censore_Flag`.

This demonstrated that both symbolic names resolve to the same global variable `1219`. The game engine handles the flag like this inside `main.scm`:

```scm
// Girlfriend Sex (GFSEX) routine gating
if $GF_Censore_Flag == 1
    return // Explicitly terminates execution, locking uncut sequences
end
```

So the value `1` means *censored* and `0` means *uncensored*. This was confirmed in-game (see [Verification Status](#verification-status)).

### Phase 4: Resolving the PC vs. PS2 Layout Split

Up to this stage, the investigation assumed that the retail PC save architecture was an exact mirror of the PS2 structure. However, manual hex injections on PC save files consistently failed to pass engine validation.

By consulting advanced save data templates and global variable tables mapped by researcher OrionSR, a critical cross-platform structural difference was discovered:

- **PS2 v1 (1.03, original release):** Stores the `$iCensoredVersion` / `$GF_Censore_Flag` state variable at offset `0x1462`.
- **PC Retail 1.0:** Stores the same variable **16 bytes (`0x10`) earlier**, at offset `0x1452`.

This offset discrepancy explains why direct PS2-based patching attempts failed on PC saves. Correcting the alignment allowed the patching utility to achieve native compatibility between the PC and PS2 v1 save formats.

### Phase 5: The Original Xbox Layout

#### The 20-byte signature header

Porting the tool to the Original Xbox platform exposed another structural anomaly: the `BLOCK` magic string starts at `0x14` instead of `0x00`.

This happens because the Xbox Dashboard kernel prefixes every game save with an uncompressed 20-byte signature at the very front of the file (`0x00` to `0x13`).

```mermaid
graph LR
    subgraph Original Xbox Save Layout
        A["0x00 to 0x13<br>20-byte HMAC-SHA1 signature"]
        B["0x14 to end of file<br>Save payload ('BLOCK' at 0x14)"]
    end
    A --> B

    style A fill:#f9f,stroke:#333,stroke-width:2px
    style B fill:#bbf,stroke:#333,stroke-width:2px
```

#### The flag offset is not explained by the header alone

The censorship flag on Xbox is at absolute offset `0x148E`. Relative to `BLOCK`, that is `0x148E − 0x14 = 0x147A`, which is **24 bytes (`0x18`) later** than the PS2 v1 position (`0x1462`).

So the 20-byte header accounts for only part of the absolute difference (`0x2C`, or 44 bytes). The remaining 24 bytes are a genuine layout difference inside the Xbox payload. Its exact cause has not been determined.

#### A different global variable index

Cross-referencing OrionSR's Xbox global variable tables also revealed that the Xbox release does not use the same SCM global index as the PC and PS2 versions:

- PC and PS2 v1 map the censorship state to **Global Variable 1219**.
- Original Xbox maps the equivalent state to **Global Variable 1223**.

This confirms that the Xbox version has both a different serialized save layout and a different internal global variable mapping, while preserving the same censorship control logic.

#### Version identification

PS2 v1 and Xbox v1 saves carry the **same 4-byte version identifier** (`4C DC 1D 64`, the four bytes after `BLOCK`). The tool tells them apart purely by where `BLOCK` is found (`0x00` vs `0x14`).

### Native HMAC-SHA1 Re-signing

The Xbox console enforces kernel-level authentication. If a save file is modified without calculating a new signature matching the modified payload, the Xbox Dashboard flags it as corrupt before the game can load.

To avoid depending on external signing programs like XSavSig, the 16-byte Xbox game signing key hidden within the game's executable (`default.xbe`) was taken from OrionSR's Xbox Save Template:

```text
E3 45 5E 30 DB 1A ED C5 A5 CC 78 7C DE 5D AA CE
```

The signature is computed with HMAC-SHA1 as specified in [RFC 2104](https://datatracker.ietf.org/doc/html/rfc2104):

$$
\mathrm{HMAC}(K,M)=
\mathrm{SHA1}((K' \oplus opad)\parallel
\mathrm{SHA1}((K' \oplus ipad)\parallel M))
$$

Where:

- $K$ is the 16-byte Xbox signing key.
- $K'$ is $K$ right-padded with zero bytes to the 64-byte SHA-1 block size (keys longer than 64 bytes would be hashed first).
- $M$ is the save data **from offset `0x14` to the end of the file**, i.e. everything after the signature, *including* the 4-byte checksum.
- $ipad$ and $opad$ are the bytes `0x36` and `0x5C` repeated 64 times.

The resulting 20-byte digest is written to offsets `0x00`–`0x13`.

> **Order matters.** The internal checksum must be recalculated *before* the signature, because the signature covers the checksum bytes.

---

## Cross-Platform Reference

| Platform | `BLOCK` at | Version ID | Flag offset (absolute) | Flag offset (relative to `BLOCK`) | Global variable |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **PC 1.0** | `0x00` | `75 81 DA 35` | `0x1452` | `0x1452` | 1219 |
| **PS2 v1 (1.03)** | `0x00` | `4C DC 1D 64` | `0x1462` | `0x1462` | 1219 |
| **Xbox v1** | `0x14` | `4C DC 1D 64` | `0x148E` | `0x147A` | 1223 |

| Platform | Checksum covers (absolute) | Checksum stored at (absolute) | Signature |
| :--- | :--- | :--- | :--- |
| **PC 1.0** | `0x00` – `0x317FB` | `0x317FC` | none |
| **PS2 v1 (1.03)** | `0x00` – `0x317FB` | `0x317FC` | none |
| **Xbox v1** | `0x14` – `0x3180F` | `0x31810` | `0x00`–`0x13`, over `0x14` to end of file |

The flag is a single byte with two valid values:

| Byte value | Meaning | Written by mode |
| :--- | :--- | :--- |
| `0x00` | Uncensored (Hot Coffee content reachable) | `uc` |
| `0x01` | Censored (Hot Coffee content locked) | `c` |

The `auto` mode reads the current byte and writes the opposite value.

### Safety checks performed by the tool

Before modifying anything, the tool verifies the file and refuses to patch it (printing an error and exiting with code `1`) if:

- the file is too small to contain a save header;
- the `BLOCK` magic string is not found at `0x00` or `0x14`;
- the `BLOCK` position and version identifier do not match one of the three platforms above;
- the file is shorter than the checksummed block plus the 4-byte checksum;
- the flag byte is anything other than `0x00` or `0x01`, which would mean the layout is not what the tool expects;
- the input and output paths are identical, so the original save is never overwritten.

If the save is already in the requested state, no output file is written.

---

## Verification Status

| Component | Status |
| :--- | :--- |
| SHA-1 and HMAC-SHA1 implementation | **Verified** against the standard FIPS SHA-1 vectors and RFC 2202 HMAC vectors, including padding boundaries, binary data and long keys. Run `lua debug.lua`. Tested on Lua 5.1, 5.3, 5.4 and LuaJIT. |
| Flag values (`0x01` censored / `0x00` uncensored) | **Confirmed in-game** by the author, and consistent with the decompiled `main.scm` check. |
| `app.lua` on different interpreters | **Tested** on Lua 5.1, 5.3 and LuaJIT. |
| Checksum and signature pipeline | **Consistent with this document.** Synthetic saves processed by the tool produce a checksum and an HMAC that match an independent implementation. |
| Xbox signature accepted by a real console or emulator | **Not verified.** The signing key, the signed byte range, and the assumption that the key is used directly as the HMAC key come from community documentation. |

The most direct test is to re-sign an **untouched, genuine Xbox save** without changing any byte and compare the result with the signature already in the file. If they match byte for byte, the key and signed range are correct. Reports are welcome.

---

## Conclusion

The investigation shows that the Hot Coffee censorship state is represented by a single global script variable whose serialized location differs across PC, PS2, and Original Xbox save formats. In addition to identifying the corresponding offsets, this work documents the checksum and Xbox HMAC validation pipeline required for valid save modification. The PC and PS2 paths and the cryptographic primitives are tested; the Xbox signing path is implemented but awaits confirmation on real hardware or an emulator.

---

## Sources & Acknowledgements

- gothi — Discovery of the raw `0x1462` data boundary via legacy patching tools. ([Tool](https://gtaforums.com/topic/196417-hot-coffee-for-ps2/))
- GTA Modding Wiki — Core definitions of the uncompressed `BLOCK` layout structures and checksum definitions. ([Website](https://gtamods.com/wiki/Saves_(GTA_SA)))
- Junior_Djjr — CLEO script structures identifying memory pools mapping to `$GF_Censore_Flag`. ([Mod](https://www.mixmods.com.br/2019/03/mod-cleo-hot-coffee-18/))
- OrionSR — Comprehensive global variable tables, PC save hex mappings, Xbox `GF_Censore_Flag` variable number, and Xbox signature key. ([010 Templates](https://gtaforums.com/topic/893779-san-andreas-save-file-companion/)) & ([Global Variables](https://gtaforums.com/topic/984028-gtasa-global-variable-table-with-official-variable-names/))
- [RFC 2104](https://datatracker.ietf.org/doc/html/rfc2104) — HMAC: Keyed-Hashing for Message Authentication.
- [RFC 2202](https://datatracker.ietf.org/doc/html/rfc2202) — Test cases for HMAC-MD5 and HMAC-SHA-1, used by `debug.lua`.
- NIST FIPS 180-4 — Secure Hash Standard (SHA-1 definition).
