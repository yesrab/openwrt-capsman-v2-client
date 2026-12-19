# External-RSN hostapd series for OpenWrt 25.12

The same 14 patches as [`../`](../README.md), rebased onto the OpenWrt
**25.12.6** hostapd package: upstream `hostapd` `2025.08.26~ca266cc2`, the
package's `src/` overlay and its 69 stock patches.  The series in `../` stays
the reference for OpenWrt 24.10 (`2024.09.15~5ace39b0`).

Verified with `scripts/patches-check.sh` against the merged, C-sorted
stock + repo series: **14 patches, 76 hunks, 0 fuzz**.

## What had to change

| patch | upstream change | port |
|---|---|---|
| `999` | `ctrl_iface.c`, `hostapd.c`, `ieee802_1x.c`, `wpa_auth_glue.c` context moved; OSEN removed (`conf->osen`) | same code at the new anchors |
| `9997` | `wpa_auth_gen_wpa_ie()` lost its OSEN branch | external RSNE override placed first in the RSN block, as before |
| `9999` / `9999a` | `struct hostapd_bss_config` no longer has `osen` | `bss->wpa != WPA_PROTO_RSN` (OSEN cannot be set any more) |
| `9999a` | `handle_auth()` gained the 802.11be MLD ACL block | SAE relay inserted after it, before the SAE queue, as before |
| `9999c` | `hostapd_setup_bss()` passes a `use_existing` variable (also set for MLD) | that variable is now always `true` |
| `9999d` | `nl80211_set_mode()` now takes a `struct i802_bss *` | same `-EALREADY` early return |
| `9999i` | function moved | `copy_sta_rrm_caps()` placed before `__check_assoc_ies()` |

`9998`, `9999b`, `9999e`–`9999h` and `9999j` applied unchanged (offsets only).

## Build

```sh
scripts/build-wpad-owrt25.sh /path/to/workdir            # ath79/generic
```

CI (`.github/workflows/wpad.yml`) runs the same script and uploads the
`wpad-mbedtls` and `hostapd-common` `.apk` packages (`PKG_RELEASE=99`).

Hardware status: the series is proven on mt76 (reference Xiaomi). On ath79
(ath9k + ath10k) it has not been validated against a live manager yet.
