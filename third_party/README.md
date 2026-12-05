# Third-party components

Blue Bloom itself is licensed under the MIT License (see [`../LICENSE`](../LICENSE)). It includes the third-party code listed below, each under its own license. Every directory keeps the upstream license files next to the code, and a `VERSION` file records exactly where the code came from.

The app ships the same information as `ThirdPartyNotices.txt` (Settings › About › Third-Party Notices). It is generated at build time from the files in this directory by [`tools/licenses/make-notices.sh`](../tools/licenses/make-notices.sh), so it always matches the code that is compiled in.

| Directory | Component | Used for | License | Upstream |
|---|---|---|---|---|
| [`libldac`](libldac) | libldac, Sony Corporation | LDAC encoder and adaptive bitrate | Apache License 2.0 (`LICENSE`, `NOTICE`) | AOSP `platform/external/libldac` at `eeee1a3` (2025-01-10) |
| [`sbc`](sbc) | SBC codec from AOSP `packages/modules/Bluetooth`, Broadcom Corporation | SBC encoder (the decoder is used by tests only) | Apache License 2.0 (`NOTICE`) | AOSP `system/embdrv/sbc` at `745ee92` (2025-03-17) |
| [`libfreeaptx`](libfreeaptx) | libfreeaptx | aptX and aptX HD encoder | GNU LGPL 2.1 or later (`COPYING`) | [regularhunter/libfreeaptx](https://github.com/regularhunter/libfreeaptx) at `476e2d5` (2026-03-25) |
| [`liblhdcv5`](liblhdcv5) | LHDC V5 Encoder | LHDC-V encoder | Apache License 2.0 with BSD FFT notices | [WillyBilly06/LHDC-V5-Encoder](https://github.com/WillyBilly06/LHDC-V5-Encoder) at `3f9d198` |
| [`lhdc_legacy`](lhdc_legacy) | LHDC Codec Library and audio_codec_common | LHDC V2–V4 and LLAC encoders | GPL-3.0 and MIT | [bcyj/LHDC_Codes](https://github.com/bcyj/LHDC_Codes) at `e11781a`, [bcyj/audio_codec_common](https://github.com/bcyj/audio_codec_common) at `9863559` |

This fork's combined app build with the LHDC Codec Library is distributed under GNU GPL version 3. Its Corresponding Source includes the Blue Bloom source, bundled third-party source, and the build definitions and scripts. The release page provides the source with the binary. The Blue Bloom source retains its MIT license. See the two LHDC directories for the exact upstream revisions, licenses and macOS build changes. [Releases](https://github.com/Ryan83602/bluebloom-lhdc/releases)

## libldac

- Copyright (C) 2003–2017 Sony Corporation. Apache License 2.0; see [`libldac/LICENSE`](libldac/LICENSE) and [`libldac/NOTICE`](libldac/NOTICE).
- Copied unmodified from upstream: `inc/`, `src/`, `abr/`, `LICENSE`, `NOTICE`. Library version 2.0.2.
- `ldac_a2dp.h` and `ldac_a2dp.c` are Blue Bloom's own A2DP wrapper (MIT), not part of upstream.

## sbc

- Copyright 1999–2012 Broadcom Corporation, with files from Open Interface and the Android Open Source Project. Apache License 2.0; the license text and the per-component attributions are in [`sbc/NOTICE`](sbc/NOTICE), taken from the root of the source repository at the same commit.
- Copied unmodified from upstream: `encoder/include` (without the unused `sbc_if.h`), `encoder/srce`, `decoder/include`, `decoder/srce`.
- `sbc_a2dp.h` and `sbc_a2dp.c` are Blue Bloom's own A2DP wrapper (MIT), not part of upstream.
- The decoder is only used by the codec tests and is not part of the app.

## libfreeaptx

- Copyright (C) 2017 Aurelien Jacobs; (C) 2018–2020 Pali Rohár; (C) 2025 Hunter Wardlaw. GNU Lesser General Public License, version 2.1 or (at your option) any later version; see [`libfreeaptx/COPYING`](libfreeaptx/COPYING).
- `freeaptx.c`, `freeaptx.h` and `COPYING` are identical to the upstream commit above.
- Blue Bloom links libfreeaptx statically. You may modify the library, rebuild Blue Bloom from the Corresponding Source to use your modifications, and reverse engineer the application to debug those modifications under LGPL 2.1.

## liblhdcv5

- William Ho's C port of the Android Open Source Project LHDC V5 encoder uses Apache License 2.0. The KISS FFT-based fixed-point FFT has separate BSD-3-Clause terms. [License](liblhdcv5/LICENSE) · [Notices](liblhdcv5/NOTICE)
- The version record identifies the source commit and Blue Bloom's extensions to bitrate selection and MTU handling. [Version record](liblhdcv5/VERSION)

## lhdc_legacy

- The LHDC Codec Library supplies the LHDC V2–V4 and LLAC encoders under GPL-3.0. Its upstream notices and their referenced license texts are included with the source. [License](lhdc_legacy/LICENSE) · [Notices](lhdc_legacy/THIRD_PARTY_NOTICES.md) · [Version record](lhdc_legacy/VERSION)
- The library's `audio_codec_common` dependency includes MIT-licensed shared math and ring buffers, with separate KISS FFT and Arm optimized-routines notices. [License](lhdc_legacy/audio_codec_common/LICENSE) · [Notices](lhdc_legacy/audio_codec_common/THIRD_PARTY_NOTICES.md) · [Arm notice](lhdc_legacy/audio_codec_common/math/platform/windows/NOTICE.math.txt)

## Test-only code outside this directory

[`tools/codectest/ldacdec`](../tools/codectest/ldacdec) contains the decoder part of [libldacdec](https://github.com/hegdi/libldacdec) (Copyright (c) 2021 Dirk Helbig, MIT License, see its `LICENSE`). It is used only by the codec tests to check the LDAC bitstream and is not part of the app.

## Trademarks

LDAC is a trademark of Sony Corporation. aptX is a trademark of Qualcomm Technologies, Inc. Bluetooth is a registered trademark of Bluetooth SIG, Inc. LHDC and LLAC are trademarks of Savitech Corp. This project uses those names to identify codec and device compatibility.
