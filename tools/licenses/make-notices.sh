#!/bin/zsh
# Generate ThirdPartyNotices.txt, the third-party notices shipped with the app: called at build time by third_party_notices in App/BUILD.bazel,
# with the content taken from each library's own license, NOTICE and VERSION in third_party, so it matches the code actually compiled in.
set -euo pipefail
out=$1 app_license=$2 ldac_license=$3 ldac_notice=$4 ldac_version=$5 sbc_notice=$6 sbc_version=$7 aptx_copying=$8 aptx_version=$9
shift 9
v5_license=$1 v5_notice=$2 v5_version=$3
legacy_version=$4 legacy_notice=$5 legacy_license=$6 common_license=$7
legacy_kiss_license=$8 aosp_kiss_notice=$9
shift 9
common_notice=$1 arm_math_notice=$2
rule='────────────────────────────────────────────────────────────'
# Line 1 of VERSION is the library name, commit and date; line 2 (if present) is the source URL of that commit
source_lines() {
    print "Source: $(head -1 $1)"
    local url=$(sed -n 2p $1)
    if [[ $url == http* ]]; then print "        $url"; fi
}
{
    print "Blue Bloom — Notices"
    print
    print "Blue Bloom is based on the MIT-licensed work of the Blue Bloom contributors (Copyright (c) 2026)."
    print "This build includes the GPL-licensed LHDC Codec Library and is distributed under GNU GPL version 3."
    print "You may copy, modify, and redistribute the combined work under those terms. It is provided without warranty."
    print "The release provides Corresponding Source with the application at https://github.com/Ryan83602/bluebloom-lhdc/releases."
    print "The individual license texts and attribution notices are included below."
    print
    print "LDAC is a trademark of Sony Corporation. aptX is a trademark of Qualcomm Technologies, Inc."
    print "Bluetooth is a registered trademark of Bluetooth SIG, Inc. LHDC and LLAC are trademarks of Savitech Corp."
    print "The fork is independently maintained and uses those names to identify codec and device compatibility."
    print; print $rule
    print "libldac — LDAC encoder"
    print "Copyright (C) 2003–2017 Sony Corporation"
    source_lines $ldac_version
    print "License: Apache License 2.0 (full text below)"
    print; print "NOTICE:"; cat $ldac_notice
    print; print $rule
    print "SBC encoder — Android Open Source Project (packages/modules/Bluetooth)"
    print "Copyright 1999–2012 Broadcom Corporation"
    source_lines $sbc_version
    print "License: Apache License 2.0 (full text below)"
    print; print "Attribution notices from the source repository's NOTICE file:"; print
    # Skip the full Apache license text at the start (a separate copy is attached below); from the first separator line on are the per-component attributions
    awk 'found || /^-----/ { found = 1; print }' $sbc_notice
    print; print $rule
    print "libfreeaptx — aptX and aptX HD encoder"
    print "Copyright (C) 2017 Aurelien Jacobs; (C) 2018–2020 Pali Rohár; (C) 2025 Hunter Wardlaw"
    source_lines $aptx_version
    print "License: GNU Lesser General Public License, version 2.1 or (at your option) any later version (full text below)"
    print
    print "Blue Bloom links libfreeaptx statically. The complete source code of libfreeaptx as used in this"
    print "build is part of Blue Bloom's source code (third_party/libfreeaptx); you may modify it and rebuild"
    print "Blue Bloom from that source to use your modified version. You may reverse engineer the application"
    print "to debug such modifications, as provided by LGPL 2.1."
    print; print $rule
    print "LHDC V5 Encoder"
    source_lines "$v5_version"
    print
    cat "$v5_notice"
    print
    cat "$v5_license"
    print; print $rule
    print "LHDC Codec Library — LHDC V2–V4 and LLAC"; print
    cat "$legacy_version" "$legacy_notice"
    print; print $rule
    print "KISS FFT notices for LHDC Codec Library and audio_codec_common"; print
    cat "$legacy_kiss_license" "$aosp_kiss_notice"
    print; print $rule
    print "GNU General Public License 3.0"; print
    cat "$legacy_license"
    print; print $rule
    print "MIT License (audio_codec_common)"; print
    cat "$common_license"
    print
    cat "$common_notice" "$arm_math_notice"
    print; print $rule
    print "Apache License 2.0"; print
    cat $ldac_license
    print; print $rule
    print "GNU Lesser General Public License 2.1"; print
    cat $aptx_copying
    print; print $rule
    print "MIT License (Blue Bloom)"; print
    cat $app_license
} > $out
