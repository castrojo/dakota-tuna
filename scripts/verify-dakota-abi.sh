#!/usr/bin/env bash
# Run INSIDE a real Project Bluefin Dakota container to verify ABI compatibility,
# zero /usr file collisions, binary loading, and GSettings schema isolation.
set -euo pipefail

STAGE_DIR="${1:?Usage: verify-dakota-abi.sh <stage-dir>}"
if [ ! -d "$STAGE_DIR/usr" ]; then
  echo "ERROR: $STAGE_DIR/usr does not exist" >&2
  exit 1
fi

ARCH="$(uname -m)"
GNU_ARCH="${ARCH}-linux-gnu"
export LD_LIBRARY_PATH="$STAGE_DIR/usr/lib/${GNU_ARCH}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

echo "=== Host OS ==="
cat /usr/lib/os-release

echo "=== Checking for forbidden paths ==="
for forbidden in "$STAGE_DIR/etc" "$STAGE_DIR/usr/sbin" "$STAGE_DIR/usr/lib/os-release" "$STAGE_DIR/usr/share/glib-2.0/schemas"; do
  if [ -e "$forbidden" ]; then
    echo "ERROR: Forbidden path in stage: $forbidden" >&2
    exit 1
  fi
done

echo "=== Checking for /usr file collisions against Dakota ==="
collisions=0
while IFS= read -r -d '' file; do
  rel="${file#"$STAGE_DIR"}"
  if [ -e "$rel" ] || [ -L "$rel" ]; then
    echo "COLLISION: $rel already exists in Dakota!" >&2
    collisions=$((collisions + 1))
  fi
done < <(find "$STAGE_DIR/usr" -type f -o -type l | tr '\n' '\0')
if [ "$collisions" -gt 0 ]; then
  echo "ERROR: Found $collisions file collisions with Dakota /usr" >&2
  exit 1
fi
echo "Zero /usr file collisions."

echo "=== Checking ldd for all ELF binaries ==="
missing=0
while IFS= read -r -d '' bin; do
  if [ "$(od -An -tx1 -N4 "$bin" 2>/dev/null | tr -d ' \n')" = "7f454c46" ]; then
    if out="$(ldd "$bin" 2>&1)"; then
      if grep -q 'not found' <<< "$out"; then
        echo "MISSING LIB in $bin:" >&2
        grep 'not found' <<< "$out" >&2
        missing=$((missing + 1))
      fi
    else
      echo "ldd failed for $bin: $out" >&2
      missing=$((missing + 1))
    fi
  fi
done < <(find "$STAGE_DIR/usr/bin" "$STAGE_DIR/usr/libexec" -type f -perm -0100 -print0 2>/dev/null)
if [ "$missing" -gt 0 ]; then
  echo "ERROR: $missing binaries have unresolved shared libraries on Dakota" >&2
  exit 1
fi
echo "All ELF binaries resolve cleanly against Dakota + bundled sysext libs."

echo "=== Smoke-testing --version ==="
for bin in tuna-compositor tuna-session tuna-shell-gtk tuna-greeter tuna-identityd runa-tuna tuna-settings; do
  if [ -x "$STAGE_DIR/usr/bin/$bin" ]; then
    "$STAGE_DIR/usr/bin/$bin" --version
  else
    echo "ERROR: Missing required binary $bin" >&2
    exit 1
  fi
done

echo "=== Checking isolated GSettings schemas ==="
SCHEMAS="$(XDG_DATA_DIRS="$STAGE_DIR/usr/share/tuna-desktop:/usr/share" gsettings list-schemas)"
for req in org.tuna.shell org.gnome.desktop.interface; do
  if ! grep -qx "$req" <<< "$SCHEMAS"; then
    echo "ERROR: Schema '$req' missing when XDG_DATA_DIRS includes /usr/share/tuna-desktop" >&2
    exit 1
  fi
done
echo "Both org.tuna.shell and org.gnome.desktop.interface are visible."

echo "=== Checking vendor PAM files ==="
test -f "$STAGE_DIR/usr/lib/pam.d/tuna-lock"
echo "Dakota ABI verification passed."
