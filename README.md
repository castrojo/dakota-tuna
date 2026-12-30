# dakota-tuna

Signed `systemd-sysext` (EROFS + `dm-verity` DDI) of [Tuna Desktop](https://tuna-os.github.io/tuna-desktop/) for [Project Bluefin Dakota](https://github.com/projectbluefin/dakota) (`x86-64`).

Drop it onto an existing Dakota system to select **Tuna Desktop** (Runa shell with automatic GTK4 fallback) or **Tuna Desktop (GTK fallback)** right from GDM — without replacing GNOME, touching `/etc`, or rebasing your OS image.

![Tuna Desktop running as a signed systemd-sysext on Project Bluefin Dakota with systemd-sysext status and bootc status](docs/screenshot-tuna-dakota.png)

> **Status:** Tuna Desktop is beta software (`v1.0.0-beta.4+main`). GNOME Shell extensions do not run under Tuna Desktop, and hardware/GPU acceleration is still actively maturing upstream. See [tuna-os/tuna-desktop](https://github.com/tuna-os/tuna-desktop) for upstream status.

## Quick Install

```bash
git clone https://github.com/castrojo/dakota-tuna.git
cd dakota-tuna
just install
```

`just install` handles everything automatically:
- Installs `tuna-sysext-verity.crt` into `/etc/verity.d/` and idempotently appends the OpenPGP key to `/etc/systemd/import-pubring.pgp` (or `.gpg` on `sysext-test` hosts) without clobbering other sysext keys.
- Configures `systemd-sysupdate`, downloads and verifies the signed DDI, enables `systemd-sysext.service`, and merges with `--image-policy=root=signed`.

Then log out to GDM, click your user, click the **gear icon**, and choose **Tuna Desktop** (or **Tuna Desktop (GTK fallback)**).

To remove (log into **GNOME** first):

```bash
just uninstall
```

## Manual Install (Without Cloning)

`systemd-sysupdate` downloads and verifies `SHA256SUMS.gpg` against `/etc/systemd/import-pubring.pgp` (or `/etc/systemd/import-pubring.gpg` when that already exists on the host — per `sysupdate.d(5)`, creating `.pgp` stops systemd from reading `.gpg`), then stages versioned `.raw` DDIs into `/var/lib/extensions/tuna-desktop.raw.v/` (per `systemd.v(7)`). Installing `tuna-sysext-verity.crt` into `/etc/verity.d/` enables `dm-verity` signature enforcement (`--image-policy=root=signed`).

```bash
RELEASE_URL="https://github.com/castrojo/dakota-tuna/releases/latest/download"

sudo install -d /etc/verity.d /etc/sysupdate.tuna-desktop.d /etc/systemd

# Install dm-verity certificate
curl -fsSL "$RELEASE_URL/tuna-sysext-verity.crt" | sudo tee /etc/verity.d/tuna-sysext-verity.crt >/dev/null

# Add OpenPGP metadata key WITHOUT clobbering existing sysext keys
# (preserves /etc/systemd/import-pubring.gpg on dakota:sysext-test hosts)
if [ -f /etc/systemd/import-pubring.gpg ] && [ ! -f /etc/systemd/import-pubring.pgp ]; then
  KEYRING=/etc/systemd/import-pubring.gpg
else
  KEYRING=/etc/systemd/import-pubring.pgp
fi
curl -fsSL "$RELEASE_URL/tuna-sysext-gpg.pgp" | sudo tee -a "$KEYRING" >/dev/null

# Install systemd-sysupdate component and transfer definitions
curl -fsSL "$RELEASE_URL/sysupdate.tuna-desktop.component" | sudo tee /etc/sysupdate.tuna-desktop.component >/dev/null
curl -fsSL "$RELEASE_URL/50-tuna-desktop.transfer" | sudo tee /etc/sysupdate.tuna-desktop.d/50-tuna-desktop.transfer >/dev/null

# Download, enable systemd-sysext, and merge
sudo /usr/lib/systemd/systemd-sysupdate --component=tuna-desktop update
sudo systemctl enable --now systemd-sysext.service
sudo systemd-sysext --image-policy=root=signed refresh
```

Then:
1. Log out to the GDM login screen.
2. Click your user, click the **gear icon** in the bottom-right corner.
3. Choose **Tuna Desktop** (Runa shell with automatic GTK4 fallback) or **Tuna Desktop (GTK fallback)**.
4. Sign in.

To switch back to GNOME, log out and select **GNOME** from the same gear menu.

## Quick One-Shot Alternative (`importctl pull-raw`)

For a quick one-off pull without configuring `systemd-sysupdate` (you will not get automatic versioned `.raw.v/` updates or rollback):

```bash
sudo importctl pull-raw --class=sysext --verify=no \
  https://github.com/castrojo/dakota-tuna/releases/latest/download/tuna-desktop-x86-64.raw.zst \
  tuna-desktop
sudo systemctl enable --now systemd-sysext.service
sudo systemd-sysext --image-policy=root=signed refresh
```

*(Install `tuna-sysext-verity.crt` into `/etc/verity.d/` first if using `--image-policy=root=signed`.)*

## Automatic Updates & Rollback

Enable systemd's built-in update timer to check for and download signed updates automatically (15 min after boot, every 2–6 hours, and Saturdays; `systemd-sysupdate-notify-sysext.socket` refreshes merged sysexts automatically):

```bash
sudo systemctl enable --now systemd-sysupdate-update.timer
```

Check installed versions or trigger an on-demand update with `updatectl` (if `systemd-sysupdated` was already running before install, restart it once so the new component appears in `updatectl list`):

```bash
updatectl list
sudo updatectl update component:tuna-desktop
```

Or run `systemd-sysupdate` directly:

```bash
sudo /usr/lib/systemd/systemd-sysupdate --component=tuna-desktop update
sudo systemd-sysext --image-policy=root=signed refresh
```

`InstancesMax=2` keeps the previous `.raw` DDI inside `/var/lib/extensions/tuna-desktop.raw.v/`. To roll back, delete the newer `.raw` file from that directory and run:

```bash
sudo systemd-sysext --image-policy=root=signed refresh
```

## Uninstall

Log into **GNOME** first, then:

```bash
sudo systemd-sysext unmerge
sudo rm -rf /var/lib/extensions/tuna-desktop.raw.v \
  /etc/sysupdate.tuna-desktop.component \
  /etc/sysupdate.tuna-desktop.d \
  /etc/verity.d/tuna-sysext-verity.crt
sudo systemd-sysext refresh
```

## Verify Signatures & Provenance

On GitHub Actions releases, `SHA256SUMS` and `.raw.zst` assets are also signed with Cosign keyless and attested with SLSA provenance:

```bash
cosign verify-blob --bundle SHA256SUMS.sigstore.json \
  --certificate-identity-regexp '^https://github\.com/castrojo/dakota-tuna/\.github/workflows/release\.yml@refs/(tags/v.+|heads/main)$' \
  --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' \
  SHA256SUMS
gh attestation verify SHA256SUMS --repo castrojo/dakota-tuna
```

## Complete Dakota Extension Transformation

Tuna Desktop does not run GNOME Shell JavaScript extensions — instead, this sysext ships and pre-enables Tuna's native Rust equivalents (matching `tuna-os/ohio`) via private compiled defaults under `/usr/share/tuna-desktop/glib-2.0/schemas/`. Switching back to **GNOME** at GDM or unmerging the sysext leaves your GNOME session and extensions completely untouched.

| Dakota GNOME Extension | Tuna Desktop Replacement | Default |
|---|---|---|
| Dash to Dock | Built-in dock (`org.tuna.shell.dock`) | On (bottom, autohide, intellihide) |
| Blur my Shell | Built-in compositor blur (`org.tuna.shell.blur`) | On (panel, dash, quick settings, popups) |
| Caffeine | Built-in Quick Settings toggle (`org.tuna.shell.caffeine`) | On |
| AppIndicator / KStatusNotifierItem | Built-in StatusNotifier tray (`org.tuna.shell.tray`) | On |
| Fuzzy Application Search | Built-in app search ranking (`org.tuna.shell.search`) | On |
| Bazaar Companion | Built-in app-menu store pages + update indicator | On (`io.github.kolunmi.Bazaar`) |
| Gradia Integration | Built-in screenshot actions (`org.tuna.shell.screenshot`) | On |
| Tiling Shell | Built-in quarter tiling + scrollable strip tiling (`Super+Shift+T`) | Quarter tiling on |
| Audio Devices Hider & Renamer | Built-in Sound menu filtering & renaming | Available |
| GSConnect | Out-of-process Rust port: **Valent** (`org.tuna.extensions.Valent`) | On |
| Custom Command Menu | Out-of-process Rust port (`org.tuna.extensions.CommandMenu`) | On |
| BudsLink Companion | Out-of-process Rust port (`org.tuna.extensions.BudsLink`) | On |
| Tailscale Quick Settings | Out-of-process Rust port (`org.tuna.extensions.Tailscale`) | On |
| Syncthing Toggle | Out-of-process Rust port (`org.tuna.extensions.Syncthing`) | Installed (opt-in) |
| Power Status Color | Out-of-process Rust port (`org.tuna.extensions.PowerStatus`) | Installed (opt-in) |

Also enabled by default (matching Ohio): editable Quick Settings (`org.tuna.shell.quick-settings`), clipboard history on `Super+V` (`org.tuna.shell.clipboard`), and shake-to-find pointer (`org.tuna.shell.pointer`).

## Architecture & Compatibility Notes

- **Zero `/usr` collisions with Dakota:**
  - Built with BuildStream 2 against Dakota's exact `freedesktop-sdk-26.08.6` and `gnome-51` junctions and cache keys.
  - GSettings schemas live under `/usr/share/tuna-desktop/glib-2.0/schemas/` (loaded via `/usr/libexec/tuna-sysext-session` and `/usr/lib/environment.d/60-tuna-desktop.conf`) so Dakota's `/usr/share/glib-2.0/schemas/gschemas.compiled` is never shadowed.
  - PAM lock-screen files live in `/usr/lib/pam.d/` — no `/etc` files or `systemd-confext` required.
  - Bundles `libseat.so.1` (not shipped on stock Dakota), following Dakota's `elements/sysext/gaming.bst` pattern.
  - Never creates `/usr/sbin` (Dakota symlinks `/usr/sbin -> bin`).
- **`bootc` overlayfs stacking limit (`bootc-filesystem(7)`):**
  - Linux limits overlayfs stacking depth to `FILESYSTEM_MAX_STACK_DEPTH = 2`. Do not combine `systemd-sysext` with `bootc usr-overlay` at the same time.
- **Compatibility with Dakota's `sysext-test` branch:**
  - Default standalone builds emit `ID=_any` so the image merges cleanly on both stock Dakota (`:stable`/`:testing`, which currently omits `SYSEXT_LEVEL` in `/usr/lib/os-release`) and `dakota:sysext-test` (`SYSEXT_LEVEL=26.08`).
  - Pass `-o sysext_catalog_mode true` to BuildStream to emit strict `ID=bluefin-dakota` + `SYSEXT_LEVEL=26.08` matching `projectbluefin/dakota`'s `include/sysext-release.yml` and `docs/sysext-catalog.md`.
- **Expected `dm-verity` kernel log message:**
  - Per Dakota's `docs/sysext-catalog.md`, mounting a third-party signed sysext logs `device-mapper: reload ioctl ... failed: Required key not available` and `verity: Root hash verification failed (-ENOKEY)`. The kernel declines the key because it only trusts the Secure Boot key; `systemd-sysext` then verifies the signature against `/etc/verity.d/` and mounts the verified image.

## Build & Release

- **Automated daily updates (GitHub Actions):** [`.github/workflows/release.yml`](.github/workflows/release.yml) runs daily at `08:00 UTC` via [`scripts/update-sources.py`](scripts/update-sources.py) to follow `projectbluefin/dakota`'s latest green `testing` junctions, track `tuna-os/tuna-desktop` (`main`) and `runa`, and verify local patches apply. When upstream changes, it builds `sysext/tuna-desktop.bst`, verifies ABI against `dakota:testing`, packs & `dm-verity`-signs the DDI, and only **after** verification passes commits the bump, tags the CalVer release, and publishes the signed GitHub Release + GHCR OCI image.
- **Trigger an immediate update:** `gh workflow run release.yml -R castrojo/dakota-tuna` (pass `-f force_release=true` to rebuild even with no upstream changes).
- **Manual release / tag:** Push a `v*` tag to run the same release pipeline without re-tracking.
- **Exo cluster (fast path):** `just exo-build` submits [`exo/build-workflow.yaml`](exo/build-workflow.yaml) to BuildGrid RE, verifies ABI inside `dakota:testing`, packs & signs the EROFS + dm-verity DDI, pushes `192.168.1.248:5000/dakota-tuna`, and publishes the GitHub Release.
- **Local static lint only:** `just lint` (never run builds or `test-repart` on a developer workstation).
