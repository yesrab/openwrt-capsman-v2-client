#!/bin/sh
# Install / update the CAP agent on an OpenWrt device. Run as root.
#
#   MANAGER=10.0.0.1 ./install.sh
#
# Environment:
#   MANAGER   manager address, or "auto" for UDP discovery (default: auto)
#   IDENTITY  CAP identity shown on the manager (default: device hostname)
#   CERT/KEY  certificate paths (default: /etc/cap/client.pem|key)
#
set -eu

DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# Pick the binary for this CPU.  `uname -m` says "mips" for both byte orders
# (ramips/mt7621 is little-endian, ath79 is big-endian), so ask OpenWrt and
# fall back to the ELF header (EI_DATA, byte 5: 1 = LSB, 2 = MSB).  Never
# install a binary of the wrong byte order: it would fail with "not found".
cap_arch() {
    case "$(uname -m)" in
        aarch64) echo aarch64; return ;;
        mips*) ;;
        *) uname -m; return ;;
    esac
    case "$(. /etc/openwrt_release 2>/dev/null; echo "${DISTRIB_ARCH:-}")" in
        mipsel_*) echo mipsel; return ;;
        mips_*)   echo mips; return ;;
    esac
    case "$(hexdump -s 5 -n 1 -e '1/1 "%d"' /bin/busybox 2>/dev/null)" in
        1) echo mipsel ;;
        2) echo mips ;;
        *) echo mips-unknown-endian ;;
    esac
}
ARCH=$(cap_arch)
BIN="${DIR}/capagent-${ARCH}"
CONF_EXAMPLE="${DIR}/capagent.conf.example"
PROG=/usr/sbin/capagent
CONF=/etc/cap/capagent.conf
INIT=/etc/init.d/capagent
MANAGER=${MANAGER:-auto}

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -x "${BIN}" ] || {
    echo "missing ${BIN}: this CPU needs capagent-${ARCH} (TARGET=${ARCH} build)" >&2
    exit 1
}

echo "==> installing ${BIN} -> ${PROG}"
[ -f "${PROG}" ] && cp -a "${PROG}" "${PROG}.orig-$(date +%s)" 2>/dev/null || true
install -m 0755 "${BIN}" "${PROG}"

mkdir -p /etc/cap
if [ ! -f "${CONF}" ]; then
    echo "==> writing ${CONF}"
    install -m 0600 "${CONF_EXAMPLE}" "${CONF}"
fi

# Keep the runtime options we need.
sed -i "s|^MANAGER=.*|MANAGER=${MANAGER}|" "${CONF}" 2>/dev/null || true
grep -q '^MANAGER=' "${CONF}" || echo "MANAGER=${MANAGER}" >> "${CONF}"
grep -q '^APPLY='   "${CONF}" || echo "APPLY=yes"   >> "${CONF}"
grep -q '^DATACHAN=' "${CONF}" || echo "DATACHAN=yes" >> "${CONF}"
[ -n "${IDENTITY:-}" ] && { grep -q '^IDENTITY=' "${CONF}" || echo "IDENTITY=${IDENTITY}" >> "${CONF}"; }

# The packaged init script must pass --apply / --datachan.
if [ -f "${INIT}" ]; then
    if grep -q 'APPLY.*--apply' "${INIT}"; then :; else
        sed -i '/SLAVES_DATAPATH.*--slaves-datapath/a\	[ "${APPLY:-no}" = yes ] && set -- "$@" --apply' "${INIT}" || true
    fi
    if grep -q 'DATACHAN.*--datachan' "${INIT}"; then :; else
        sed -i '/APPLY.*--apply/a\	[ "${DATACHAN:-no}" = yes ] && set -- "$@" --datachan' "${INIT}" || true
    fi
fi

echo "==> certificate check"
for f in /etc/cap/client.pem /etc/cap/client.key; do
    [ -f "$f" ] || echo "WARNING: $f missing (enroll the CAP first)"
done

echo "==> enabling and restarting capagent"
${INIT} enable 2>/dev/null || true
${INIT} restart 2>/dev/null || ${INIT} start 2>/dev/null || true
sleep 2
ps | grep -v grep | grep "${PROG}" || echo "capagent is not running; check 'logread'"
