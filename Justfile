set shell := ["bash", "-euo", "pipefail", "-c"]

version := `tr -d '[:space:]' < VERSION`

default:
    @just --list

# Install and enable the signed Tuna Desktop sysext on Dakota
install:
    #!/usr/bin/env bash
    set -euo pipefail
    sudo install -d /etc/verity.d /etc/sysupdate.tuna-desktop.d /etc/systemd

    # Install dm-verity certificate
    sudo install -m 0644 keys/tuna-sysext-verity.crt /etc/verity.d/tuna-sysext-verity.crt

    # Append OpenPGP metadata key idempotently without clobbering existing sysext keys
    if [ -f /etc/systemd/import-pubring.gpg ] && [ ! -f /etc/systemd/import-pubring.pgp ]; then
      KEYRING=/etc/systemd/import-pubring.gpg
    else
      KEYRING=/etc/systemd/import-pubring.pgp
    fi
    FPR="$(gpg --show-keys --with-colons keys/tuna-sysext-gpg.pgp | awk -F: '/^fpr:/{print $10; exit}')"
    if [ -s "$KEYRING" ] && gpg --show-keys --with-colons "$KEYRING" 2>/dev/null | grep -qxF "fpr:::::::::${FPR}:"; then
      echo "OpenPGP key ${FPR} already present in ${KEYRING}."
    else
      sudo tee -a "$KEYRING" < keys/tuna-sysext-gpg.pgp >/dev/null
      echo "Added OpenPGP key ${FPR} to ${KEYRING}."
    fi

    # Install systemd-sysupdate component and transfer definitions
    sudo install -m 0644 sysupdate.tuna-desktop.component /etc/sysupdate.tuna-desktop.component
    sudo install -m 0644 sysupdate.tuna-desktop.d/50-tuna-desktop.transfer /etc/sysupdate.tuna-desktop.d/50-tuna-desktop.transfer

    # Download, verify, enable systemd-sysext, and merge
    sudo /usr/lib/systemd/systemd-sysupdate --component=tuna-desktop update
    sudo systemctl enable --now systemd-sysext.service
    sudo systemd-sysext --image-policy=root=signed refresh

    echo ""
    echo "Tuna Desktop sysext installed and active."
    echo "1. Log out to the GDM login screen."
    echo "2. Click your user, then click the gear icon in the bottom-right corner."
    echo "3. Choose 'Tuna Desktop' (or 'Tuna Desktop (GTK fallback)') and sign in."
    echo ""
    echo "Optional: enable automatic signed updates with:"
    echo "  sudo systemctl enable --now systemd-sysupdate-update.timer"

# Remove the Tuna Desktop sysext from Dakota
uninstall:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "${XDG_CURRENT_DESKTOP:-}" == *Tuna* || "${XDG_CURRENT_DESKTOP:-}" == *Runa* ]]; then
      echo "ERROR: Log out and sign into GNOME before uninstalling Tuna Desktop." >&2
      exit 1
    fi
    sudo systemd-sysext unmerge
    sudo rm -rf \
      /var/lib/extensions/tuna-desktop.raw.v \
      /etc/sysupdate.tuna-desktop.component \
      /etc/sysupdate.tuna-desktop.d \
      /etc/verity.d/tuna-sysext-verity.crt
    sudo systemd-sysext refresh
    echo "Tuna Desktop sysext removed."

# Static shell & Python validation (safe on localhost)
lint:
    bash -n scripts/*.sh
    if command -v shellcheck >/dev/null 2>&1; then shellcheck scripts/*.sh; fi
    python3 -m py_compile scripts/update-sources.py
    python3 scripts/update-sources.py --check-pins

# Submit build, Dakota ABI verification, signing & publish workflow to exo
exo-build ref="main" publish="true":
    argo submit -n argo exo/build-workflow.yaml -p ref="{{ref}}" -p publish-github-release="{{publish}}" --watch

# Pack staged rootfs into a signed or unsigned EROFS + dm-verity sysext DDI
package key="" cert="":
    VERITY_SIGNING_KEY="{{key}}" VERITY_SIGNING_CERT="{{cert}}" ./scripts/pack-sysext.sh

# Verify a built .raw sysext image
verify raw cert="":
    ./scripts/verify-sysext.sh "{{raw}}" "{{cert}}"

# Ephemeral dm-verity packaging smoke test (run in CI or cluster, never localhost)
test-repart:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p \
      "$tmp/stage/usr/bin" \
      "$tmp/stage/usr/libexec/tuna-extensions" \
      "$tmp/stage/usr/lib/x86_64-linux-gnu" \
      "$tmp/stage/usr/lib/pam.d" \
      "$tmp/stage/usr/lib/environment.d" \
      "$tmp/stage/usr/lib/systemd/user/localsearch-3.service.d" \
      "$tmp/stage/usr/lib/extension-release.d" \
      "$tmp/stage/usr/share/wayland-sessions" \
      "$tmp/stage/usr/share/tuna/extensions" \
      "$tmp/stage/usr/share/tuna-desktop/glib-2.0/schemas" \
      "$tmp/stage/usr/share/xdg-desktop-portal/portals"
    for f in tuna-compositor tuna-session tuna-shell-gtk runa-tuna tuna-settings; do
      printf '#!/bin/sh\n' > "$tmp/stage/usr/bin/$f"
      chmod 0755 "$tmp/stage/usr/bin/$f"
    done
    cp files/tuna-sysext-session "$tmp/stage/usr/libexec/tuna-sysext-session"
    chmod 0755 "$tmp/stage/usr/libexec/tuna-sysext-session"
    printf '#!/bin/sh\n' > "$tmp/stage/usr/libexec/tuna-extensions/tuna-ext-command-menu"
    chmod 0755 "$tmp/stage/usr/libexec/tuna-extensions/tuna-ext-command-menu"
    touch "$tmp/stage/usr/share/tuna/extensions/org.tuna.extensions.Tailscale.toml"
    touch "$tmp/stage/usr/lib/x86_64-linux-gnu/libseat.so.1"
    touch "$tmp/stage/usr/share/wayland-sessions/tuna.desktop"
    touch "$tmp/stage/usr/share/wayland-sessions/tuna-gtk.desktop"
    touch "$tmp/stage/usr/lib/pam.d/tuna-lock"
    cp files/60-tuna-desktop.conf "$tmp/stage/usr/lib/environment.d/60-tuna-desktop.conf"
    touch "$tmp/stage/usr/lib/systemd/user/tuna-session.target"
    cp files/50-tuna-session-class.conf "$tmp/stage/usr/lib/systemd/user/localsearch-3.service.d/50-tuna-session-class.conf"
    cp files/zz3-dakota-tuna-defaults.gschema.override "$tmp/stage/usr/share/tuna-desktop/glib-2.0/schemas/zz3-dakota-tuna-defaults.gschema.override"
    touch "$tmp/stage/usr/share/tuna-desktop/glib-2.0/schemas/gschemas.compiled"
    touch "$tmp/stage/usr/share/xdg-desktop-portal/portals/tuna.portal"
    printf 'ID=_any\nARCHITECTURE=x86-64\nSYSEXT_SCOPE=system\nSYSEXT_ID=tuna-desktop\nSYSEXT_VERSION_ID=0.0.0\nIMAGE_ID=tuna-desktop\nIMAGE_VERSION=0.0.0\nEXTENSION_RELOAD_MANAGER=1\n' \
      > "$tmp/stage/usr/lib/extension-release.d/extension-release.tuna-desktop"
    openssl req -x509 -newkey rsa:3072 -sha256 -days 1 -nodes \
      -subj '/CN=Test Verity' -keyout "$tmp/test.key" -out "$tmp/test.crt" 2>/dev/null
    TUNA_SYSEXT_VERSION=v0.0.0 TARGET_ARCH=x86-64 STAGE_DIR="$tmp/stage" OUT_DIR="$tmp/out" \
      OUT_RAW="$tmp/out/tuna-desktop-0.0.0-x86-64.raw" \
      VERITY_SIGNING_KEY="$tmp/test.key" VERITY_SIGNING_CERT="$tmp/test.crt" \
      ./scripts/pack-sysext.sh
    ./scripts/verify-sysext.sh "$tmp/out/tuna-desktop-0.0.0-x86-64.raw" "$tmp/test.crt"
