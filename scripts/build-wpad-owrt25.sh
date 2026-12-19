#!/bin/sh
# Build the external-RSN wpad-mbedtls (+ matching hostapd-common) for an
# OpenWrt 25.12 target with the official SDK.  Output: .apk packages.
#
#   scripts/build-wpad-owrt25.sh WORKDIR [TARGET [SUBTARGET]]
#
# Default target: ath79/generic (TP-Link Archer A7/C7, big-endian mips_24kc).
# The SDK is downloaded once into WORKDIR and verified against the pinned
# SHA-256.  hostapd and its dependencies come from the SDK's own `base` feed
# (the same v25.12.6 tree the SDK was built from), so nothing is copied by
# hand from a separate checkout.
#
# What is changed in the stock hostapd package:
#   * patches/openwrt-25.12/*.patch are added to its patches/ directory; they
#     sort after the stock 0xx-8xx series, exactly as OpenWrt applies them
#     (scripts/patches-check.sh verifies the merged order, 0 fuzz);
#   * CONFIG_EXTERNAL_RSN_AUTH=y in files/hostapd-full.config;
#   * PKG_RELEASE=99, so a stock wpad/hostapd-common update does not replace
#     the patched build;
#   * only wpad-mbedtls and hostapd-common are built.
#
# The patched binary must contain external_rsn_ie, external_rsn_sae and
# EXT_AUTH_MGMT_TX: capagent probes /usr/sbin/wpad for those strings.
set -eu

[ $# -ge 1 ] || { echo "usage: $0 WORKDIR [TARGET [SUBTARGET]]" >&2; exit 2; }
WORK=$1
TARGET=${2:-ath79}
SUBTARGET=${3:-generic}
REPO=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATCHES=$REPO/patches/openwrt-25.12

OWRT_VER=25.12.6
SDK_NAME=openwrt-sdk-${OWRT_VER}-${TARGET}-${SUBTARGET}_gcc-14.3.0_musl.Linux-x86_64
SDK_URL=https://downloads.openwrt.org/releases/${OWRT_VER}/targets/${TARGET}/${SUBTARGET}/${SDK_NAME}.tar.zst
case "${TARGET}/${SUBTARGET}" in
	# from $SDK_URL's directory sha256sums
	ath79/generic)
		SDK_SHA256=941c19d4787944e569bc0ca7fb4b6d0f4387ba24d188900bf0ffb6787fee31c6 ;;
	*)
		echo "no pinned SDK hash for ${TARGET}/${SUBTARGET}; add it here" >&2
		exit 2 ;;
esac

say() { echo "[wpad-owrt25] $*" >&2; }

for tool in curl sha256sum tar zstd make python3 strings; do
	command -v "$tool" >/dev/null 2>&1 ||
		{ say "host prerequisite missing: $tool"; exit 1; }
done
ls "$PATCHES"/*.patch >/dev/null 2>&1 || { say "no patches in $PATCHES"; exit 1; }

mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
SDK=$WORK/sdk

if [ ! -f "$SDK/rules.mk" ]; then
	say "downloading $SDK_NAME"
	curl -fsSL --retry 3 --proto '=https' -o "$WORK/sdk.tar.zst.part" "$SDK_URL"
	echo "$SDK_SHA256  $WORK/sdk.tar.zst.part" | sha256sum -c - >&2 || {
		rm -f "$WORK/sdk.tar.zst.part"; say "SDK checksum mismatch"; exit 1; }
	mkdir -p "$SDK"
	tar --zstd -xf "$WORK/sdk.tar.zst.part" -C "$SDK" --strip-components=1
	rm -f "$WORK/sdk.tar.zst.part"
fi

cd "$SDK"

# 1. Only the base feed: hostapd and every dependency it has live there.
#    Pinned to the release tag rather than parsed from the SDK's
#    feeds.conf.default, whose base line format differs between releases.
echo "src-git base https://github.com/openwrt/openwrt.git;v${OWRT_VER}" > feeds.conf
say "feeds: $(cat feeds.conf)"
./scripts/feeds update base >&2
./scripts/feeds install hostapd >&2

PKG=$SDK/feeds/base/package/network/services/hostapd
[ -f "$PKG/Makefile" ] || { say "hostapd package not found at $PKG"; exit 1; }

# 2. Patches, build flag, release bump, variants.
cp "$PATCHES"/*.patch "$PKG/patches/"
grep -q '^CONFIG_EXTERNAL_RSN_AUTH=y' "$PKG/files/hostapd-full.config" ||
	printf '\nCONFIG_EXTERNAL_RSN_AUTH=y\n' >> "$PKG/files/hostapd-full.config"
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=99/' "$PKG/Makefile"
python3 - "$PKG/Makefile" <<'PY'
import sys
p = sys.argv[1]
keep = ('hostapd-common', 'wpad-mbedtls')
out = []
for line in open(p).read().splitlines():
    if line.startswith('$(eval $(call BuildPackage,') and \
       not any('BuildPackage,' + k + ')' in line for k in keep):
        out.append('#' + line)
    else:
        out.append(line)
open(p, 'w').write('\n'.join(out) + '\n')
PY

# 3. Configure: nothing but the two packages (and what they pull in).
cat > .config <<EOF
CONFIG_TARGET_${TARGET}=y
CONFIG_TARGET_${TARGET}_${SUBTARGET}=y
# CONFIG_ALL is not set
# CONFIG_ALL_NONSHARED is not set
# CONFIG_ALL_KMODS is not set
# CONFIG_SIGNED_PACKAGES is not set
CONFIG_PACKAGE_wpad-mbedtls=m
CONFIG_PACKAGE_hostapd-common=m
EOF
make defconfig >&2
grep -E '^CONFIG_PACKAGE_(wpad-mbedtls|hostapd-common)=' .config >&2

# 4. Build.  Dependencies are compiled as needed by the package build.
make -j"$(nproc)" package/hostapd/compile >&2 ||
	make -j1 V=s package/hostapd/compile >&2

# 5. Verify the patched binary carries what capagent probes for.
#    The multicall binary is usr/sbin/wpad; /etc/init.d/wpad is a script.
BIN=
for f in $(find "$SDK/build_dir" -type f -path '*/usr/sbin/wpad' 2>/dev/null); do
	case "$(file -b "$f")" in ELF*) BIN=$f; break ;; esac
done
[ -n "$BIN" ] || { say "built wpad ELF binary not found"; exit 1; }
say "$(file -b "$BIN")"
say "binary: $BIN"
for s in external_rsn_ie external_rsn_sae EXT_AUTH_MGMT_TX external_rsn_auth; do
	if strings -a "$BIN" | grep -q "$s"; then
		say "  has $s"
	else
		say "  MISSING $s"; exit 1
	fi
done

OUT=$WORK/out
rm -rf "$OUT"; mkdir -p "$OUT"
find "$SDK/bin/packages" -type f \( -name 'wpad-mbedtls*.apk' -o \
	-name 'hostapd-common*.apk' \) -exec cp {} "$OUT/" \;
ls "$OUT"/wpad-mbedtls*.apk "$OUT"/hostapd-common*.apk >/dev/null || {
	say "packages not produced"; exit 1; }
( cd "$OUT" && sha256sum ./*.apk ) >&2
echo "$OUT"
