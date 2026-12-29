#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${TUNA_SYSEXT_VERSION:-$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")}"
VERSION_NO_V="${VERSION#v}"

case "${TARGET_ARCH:-$(uname -m)}" in
  x86_64|amd64|x86-64)
    SYSEXT_ARCH="x86-64"
    ;;
  aarch64|arm64)
    SYSEXT_ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: ${TARGET_ARCH:-$(uname -m)}" >&2
    exit 1
    ;;
esac

IMAGE_NAME="${IMAGE_NAME:-tuna-desktop}"
STAGE_DIR="${STAGE_DIR:-$REPO_ROOT/build/stage-${VERSION}-${SYSEXT_ARCH}}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
OUT_RAW="${OUT_RAW:-$OUT_DIR/${IMAGE_NAME}-${VERSION_NO_V}-${SYSEXT_ARCH}.raw}"
OUT_ROOTFS="${OUT_ROOTFS:-$OUT_DIR/${IMAGE_NAME}-${VERSION_NO_V}-${SYSEXT_ARCH}.rootfs.tar.zst}"

if [ ! -d "$STAGE_DIR" ]; then
  echo "Staging directory does not exist: $STAGE_DIR" >&2
  exit 1
fi

for forbidden in "$STAGE_DIR/usr/sbin" "$STAGE_DIR/etc" "$STAGE_DIR/usr/lib/os-release" "$STAGE_DIR/usr/share/glib-2.0/schemas"; do
  if [ -e "$forbidden" ]; then
    echo "ERROR: $forbidden must not exist in a Dakota sysext" >&2
    exit 1
  fi
done

# BuildStream 2 CAS only tracks the executable bit; container umask can leave
# group/world-writable files (which makes systemd --user log warnings).
chmod -R go-w "$STAGE_DIR"

mkdir -p "$OUT_DIR"
rm -f "$OUT_RAW" "${OUT_RAW}.zst" "$OUT_ROOTFS"

export SOURCE_DATE_EPOCH=0
export SYSTEMD_REPART_MKFS_OPTIONS_EROFS='--all-root -zzstd,level=7 -C65536'

SEED_UUID="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_DNS, f"dakota-{sys.argv[1]}-{sys.argv[2]}-{sys.argv[3]}"))' "$IMAGE_NAME" "$VERSION_NO_V" "$SYSEXT_ARCH")"

REPART_ARGS=(
  --offline=yes
  --empty=create
  --size=auto
  --dry-run=no
  --root="$STAGE_DIR"
  --architecture="$SYSEXT_ARCH"
  --seed="$SEED_UUID"
)

if [ -n "${VERITY_SIGNING_KEY:-}" ] && [ -n "${VERITY_SIGNING_CERT:-}" ]; then
  REPART_ARGS+=(
    --definitions="$REPO_ROOT/repart.d"
    --private-key="$VERITY_SIGNING_KEY"
    --certificate="$VERITY_SIGNING_CERT"
  )
else
  echo "WARNING: VERITY_SIGNING_KEY/VERITY_SIGNING_CERT not set; building unsigned verity DDI" >&2
  REPART_ARGS+=(
    --definitions="$REPO_ROOT/repart.d-unsigned"
  )
fi

systemd-repart "${REPART_ARGS[@]}" "$OUT_RAW"

if command -v systemd-dissect >/dev/null 2>&1; then
  systemd-dissect --validate "$OUT_RAW"
fi

zstd -19 -T0 -f -k "$OUT_RAW"
tar --sort=name --mtime="@0" --owner=0 --group=0 --numeric-owner \
  -C "$STAGE_DIR" -cf - . | zstd -19 -T0 -f -o "$OUT_ROOTFS"

echo "Built $OUT_RAW, ${OUT_RAW}.zst, and $OUT_ROOTFS"
