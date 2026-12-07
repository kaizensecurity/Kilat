#!/usr/bin/env bash
#
# fetch-engines.sh — download the MASQUE engines kilat needs.
# Binaries are NOT redistributed in this repo (sing-box is GPL-3.0);
# they are fetched from the upstream project releases and checksum-verified.
#
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH="$(uname -m)"

USQUE_VER="v4.2.1"
SB_VER="v1.14.7-lx.49"

# asset-name tokens + pinned sha256 per platform
case "$OS-$ARCH" in
  darwin-arm64)
    USQUE_ARCH="darwin_arm64"; SB_ARCH="darwin-arm64"
    USQUE_SHA="4ed783d8e3a404a35503a20e9d9281750ef25d4cac0e58270afe882c5b071e78"
    SB_SHA="4440ff126263d951f732204effbf019649f38cb466ccb3595f3739c1dd4dbaf5" ;;
  darwin-x86_64)
    USQUE_ARCH="darwin_amd64"; SB_ARCH="darwin-amd64"
    USQUE_SHA="d76623b811342ed26f0e3ab918fbb1c975ad5d728b0d646074794aa563300aff"
    SB_SHA="ae7ca6e2bd9c5681eec507bd1c56ca6a65a238e54b25d190ba9c5b90b896f5fc" ;;
  linux-aarch64)
    USQUE_ARCH="linux_arm64"; SB_ARCH="linux-arm64"
    USQUE_SHA="8e8b0e141b59088eb1331876ad67a24e7ed4eb23ea6174bf63452d7545e2d002"
    SB_SHA="3243fa2db6e5067aee42d0092ff1eb64d4788adeb2bf8eef27b0a6cba5e9f311" ;;
  linux-x86_64)
    USQUE_ARCH="linux_amd64"; SB_ARCH="linux-amd64"
    USQUE_SHA="a3ad4dce52cc33825fd8bfab520bb2a03f80891b69920819aa391d6a42c6bf10"
    SB_SHA="8cd00d78b045ea34e995af6e8754e9e8dcbdb5e94dd7c774de909f4a553ee09f" ;;
  *)
    echo "fetch-engines.sh: unsupported platform $OS-$ARCH" >&2; exit 1 ;;
esac

asset_url() { # REPO TAG NAME-PATTERN -> browser_download_url (API, may 403)
  curl -fsSL "https://api.github.com/repos/$1/releases/tags/$2" 2>/dev/null \
    | grep -oE '"browser_download_url": *"[^"]*"' \
    | cut -d'"' -f4 \
    | grep -E "$3" | head -1 || true
}

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi
}

verify() { # FILE EXPECTED-SHA WHAT
  local got
  got="$(sha256 "$1" | cut -d' ' -f1)"
  [[ "$got" == "$2" ]] || { echo "fetch-engines.sh: $3 checksum MISMATCH ($got)" >&2; exit 1; }
  echo "  ok  $3 sha256 verified"
}

# an existing binary only counts if it RUNS on this OS and matches the pin
usable() { # FILE EXPECTED-SHA
  [[ -x "${1:-}" ]] || return 1
  "$1" version >/dev/null 2>&1 || return 1
  [[ "$(sha256 "$1" | cut -d' ' -f1)" == "$2" ]]
}

mkdir -p "$HERE/masque" "$HERE/singbox"

if usable "$HERE/masque/usque" "$USQUE_SHA"; then
  echo "== usque already present — verifying =="
  verify "$HERE/masque/usque" "$USQUE_SHA" usque
else
  echo "== fetching usque $USQUE_VER ($USQUE_ARCH) =="
  url="$(asset_url Diniboy1123/usque "$USQUE_VER" "${USQUE_ARCH}\.zip$")"
  [[ -n "$url" ]] || url="https://github.com/Diniboy1123/usque/releases/download/$USQUE_VER/usque_${USQUE_VER#v}_${USQUE_ARCH}.zip"
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/usque.zip" "$url"
  unzip -qo "$tmp/usque.zip" -d "$tmp"
  find "$tmp" -name usque -type f -exec mv {} "$HERE/masque/usque" \;
  chmod +x "$HERE/masque/usque"
  verify "$HERE/masque/usque" "$USQUE_SHA" usque
  rm -rf "$tmp"
fi

SB_EXISTING=""
for c in "$HERE"/singbox/sing-box-*/sing-box; do
  if usable "$c" "$SB_SHA"; then SB_EXISTING="$c"; break; fi
done
if [[ -n "$SB_EXISTING" ]]; then
  echo "== sing-box already present — verifying =="
  verify "$SB_EXISTING" "$SB_SHA" sing-box
else
  echo "== fetching sing-box-lx $SB_VER ($SB_ARCH) =="
  url="$(asset_url Leadaxe/sing-box-lx "$SB_VER" "${SB_ARCH}\.(zip|tar\.gz)$")"
  [[ -n "$url" ]] || url="https://github.com/Leadaxe/sing-box-lx/releases/download/$SB_VER/sing-box-1.14.7-lx.49-${SB_ARCH}.tar.gz"
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/sb.bin" "$url"
  case "$url" in
    *.tar.gz) tar -xzf "$tmp/sb.bin" -C "$tmp" ;;
    *)        unzip -qo "$tmp/sb.bin" -d "$tmp" ;;
  esac
  mkdir -p "$HERE/singbox/sing-box-1.14.7-lx.49-$SB_ARCH"
  find "$tmp" -name sing-box -type f | head -1 | xargs -I{} mv {} "$HERE/singbox/sing-box-1.14.7-lx.49-$SB_ARCH/sing-box"
  chmod +x "$HERE/singbox/sing-box-1.14.7-lx.49-$SB_ARCH/sing-box"
  verify "$HERE/singbox/sing-box-1.14.7-lx.49-$SB_ARCH/sing-box" "$SB_SHA" sing-box
  rm -rf "$tmp"
fi

echo "== engines ready =="
"$HERE/masque/usque" version | head -1
"$HERE/singbox/sing-box-1.14.7-lx.49-$SB_ARCH/sing-box" version | head -1
