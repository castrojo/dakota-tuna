# Drop-in systemd-sysext payload for Tuna Desktop (Runa + GTK4 fallback)
# on Project Bluefin Dakota. Zero collisions with Dakota's /usr/share/glib-2.0
# compiled schemas, /usr/sbin -> bin symlink, or gnome*.desktop sessions.
kind: manual

sources:
- kind: local
  path: files/tuna-sysext-session
- kind: local
  path: files/60-tuna-desktop.conf
- kind: local
  path: files/50-tuna-session-class.conf
- kind: local
  path: files/zz3-dakota-tuna-defaults.gschema.override

build-depends:
- core/sandbox-tools.bst
- freedesktop-sdk.bst:public-stacks/runtime-minimal.bst
- gnome-build-meta.bst:sdk/glib.bst
- freedesktop-sdk.bst:components/libseat.bst
- tuna/tuna-desktop.bst
- tuna/runa.bst
- tuna/xprop.bst

variables:
  (@): include/sysext-variables.yml
  strip-binaries: ''
  extension: tuna-desktop
  extension-version: '2026.12.29.1'
  sysext-id-field: '_any'
  (?):
  - sysext_catalog_mode:
      sysext-id-field: '%{sysext-os-id}'

config:
  install-commands:
  - |
    set -eu
    root='%{install-root}'
    usr="$root/usr"
    lib="$root%{libdir}"
    mkdir -p "$usr/bin" "$usr/libexec" "$lib" \
      "$usr/lib/pam.d" \
      "$usr/lib/environment.d" \
      "$usr/lib/systemd/user/localsearch-3.service.d" \
      "$usr/lib/extension-release.d" \
      "$usr/share/wayland-sessions" \
      "$usr/share/applications" \
      "$usr/share/dbus-1/services" \
      "$usr/share/xdg-desktop-portal/portals" \
      "$usr/share/gnome-control-center/keybindings" \
      "$usr/share/tuna-desktop/glib-2.0/schemas" \
      "$usr/share/licenses"

    # Required Tuna + Runa binaries
    for bin in \
      tuna-compositor tuna-session tuna-shell-gtk tuna-ibus-bridge \
      tuna-wallpaper-svg tuna-x11-frames tuna-greeter tuna-identityd \
      runa-tuna tuna-settings xprop
    do
      install -Dm0755 "/usr/bin/$bin" "$usr/bin/$bin"
    done

    # Optional binaries built by newer tuna-desktop commits
    for bin in tuna-extensions tuna-crash-agent tuna-mcp tuna-read-aloud; do
      if [ -x "/usr/bin/$bin" ]; then
        install -Dm0755 "/usr/bin/$bin" "$usr/bin/$bin"
      fi
    done

    # Libexec helpers and session wrapper
    install -Dm0755 tuna-sysext-session "$usr/libexec/tuna-sysext-session"
    for helper in /usr/libexec/tuna-geoclue-agent-policy /usr/libexec/tuna-dictation-engine; do
      if [ -x "$helper" ]; then
        install -Dm0755 "$helper" "$usr/libexec/$(basename "$helper")"
      fi
    done
    if [ -d /usr/libexec/tuna-extensions ]; then
      cp -a /usr/libexec/tuna-extensions "$usr/libexec/"
    fi

    # Bundle libseat.so.1 (not shipped on stock Dakota, same pattern as dakota gaming.bst)
    cp -a "%{libdir}"/libseat.so.1* "$lib/"

    # Wayland sessions (never touch or shadow gnome*.desktop)
    cat >"$usr/share/wayland-sessions/tuna.desktop" <<'EOF'
    [Desktop Entry]
    Name=Tuna Desktop
    Comment=Tuna Desktop, with its shell and settings drawn by Rune
    Exec=env TUNA_SHELL_BIN=runa-tuna /usr/libexec/tuna-sysext-session
    TryExec=/usr/libexec/tuna-sysext-session
    Type=Application
    DesktopNames=Runa;Tuna;GNOME;
    X-GDM-SessionRegisters=true
    EOF

    cat >"$usr/share/wayland-sessions/tuna-gtk.desktop" <<'EOF'
    [Desktop Entry]
    Name=Tuna Desktop (GTK fallback)
    Comment=Tuna Desktop (GNOME-style shell with optional scrollable tiling)
    Exec=/usr/libexec/tuna-sysext-session
    TryExec=/usr/libexec/tuna-sysext-session
    Type=Application
    DesktopNames=Tuna;GNOME;
    X-GDM-SessionRegisters=true
    EOF

    # Private GSettings schemas under /usr/share/tuna-desktop/glib-2.0/schemas
    # so Dakota's /usr/share/glib-2.0/schemas/gschemas.compiled is never shadowed.
    for schema in /usr/share/glib-2.0/schemas/org.tuna.*.gschema.xml; do
      if [ -f "$schema" ]; then
        install -Dm0644 "$schema" "$usr/share/tuna-desktop/glib-2.0/schemas/$(basename "$schema")"
      fi
    done
    install -Dm0644 zz3-dakota-tuna-defaults.gschema.override \
      "$usr/share/tuna-desktop/glib-2.0/schemas/zz3-dakota-tuna-defaults.gschema.override"
    glib-compile-schemas --strict "$usr/share/tuna-desktop/glib-2.0/schemas"

    # Tuna extension ports, manifests, icons, screenshots, and private schemas
    if [ -d /usr/share/tuna/extensions ]; then
      mkdir -p "$usr/share/tuna"
      cp -a /usr/share/tuna/extensions "$usr/share/tuna/"
      if [ -d "$usr/share/tuna/extensions/schemas" ]; then
        glib-compile-schemas --strict "$usr/share/tuna/extensions/schemas"
      fi
    fi

    # Vendor PAM files in /usr/lib/pam.d (no /etc or confext required)
    for pam in tuna-lock tuna-lock-fingerprint; do
      if [ -f "/etc/pam.d/$pam" ]; then
        install -Dm0644 "/etc/pam.d/$pam" "$usr/lib/pam.d/$pam"
      fi
    done

    # Systemd user units
    for unit in /usr/lib/systemd/user/tuna-*; do
      if [ -f "$unit" ]; then
        install -Dm0644 "$unit" "$usr/lib/systemd/user/$(basename "$unit")"
      fi
    done

    # Environment drop-in and LocalSearch session-class drop-in
    install -Dm0644 60-tuna-desktop.conf "$usr/lib/environment.d/60-tuna-desktop.conf"
    install -Dm0644 50-tuna-session-class.conf "$usr/lib/systemd/user/localsearch-3.service.d/50-tuna-session-class.conf"

    # D-Bus activation services
    for svc in org.tunaos.Identity1.service org.kde.StatusNotifierWatcher.service org.tuna.ReadAloud.service org.tuna.Extensions.service; do
      if [ -f "/usr/share/dbus-1/services/$svc" ]; then
        install -Dm0644 "/usr/share/dbus-1/services/$svc" "$usr/share/dbus-1/services/$svc"
      fi
    done

    # XDG desktop portals
    install -Dm0644 /usr/share/xdg-desktop-portal/portals/tuna.portal \
      "$usr/share/xdg-desktop-portal/portals/tuna.portal"
    install -Dm0644 /usr/share/xdg-desktop-portal/tuna-portals.conf \
      "$usr/share/xdg-desktop-portal/tuna-portals.conf"

    # Keybindings & applications
    install -Dm0644 /usr/share/gnome-control-center/keybindings/50-tuna-shell.xml \
      "$usr/share/gnome-control-center/keybindings/50-tuna-shell.xml"
    for app in org.tuna.Extensions.desktop org.tunaos.Settings.desktop; do
      if [ -f "/usr/share/applications/$app" ]; then
        install -Dm0644 "/usr/share/applications/$app" "$usr/share/applications/$app"
      fi
    done
    if [ -f /usr/share/icons/hicolor/scalable/apps/org.tuna.Extensions.svg ]; then
      install -Dm0644 /usr/share/icons/hicolor/scalable/apps/org.tuna.Extensions.svg \
        "$usr/share/icons/hicolor/scalable/apps/org.tuna.Extensions.svg"
    fi
    if [ -f /usr/share/gnome-shell/search-providers/org.tuna.Extensions.search-provider.ini ]; then
      install -Dm0644 /usr/share/gnome-shell/search-providers/org.tuna.Extensions.search-provider.ini \
        "$usr/share/gnome-shell/search-providers/org.tuna.Extensions.search-provider.ini"
    fi
    if [ -f /usr/share/polkit-1/actions/org.tunaos.settings.disk.policy ]; then
      install -Dm0644 /usr/share/polkit-1/actions/org.tunaos.settings.disk.policy \
        "$usr/share/polkit-1/actions/org.tunaos.settings.disk.policy"
    fi

    # Session-scoped desktop entry overrides (never touch host /usr/share/applications)
    mkdir -p \
      "$usr/share/tuna-desktop/session-overrides/applications" \
      "$usr/share/tuna-desktop/runa-overrides/applications"
    cat >"$usr/share/tuna-desktop/session-overrides/applications/com.mattjakeman.ExtensionManager.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=Extension Manager
    NoDisplay=true
    Hidden=true
    EOF
    cat >"$usr/share/tuna-desktop/runa-overrides/applications/org.gnome.Settings.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=Settings
    NoDisplay=true
    Hidden=true
    EOF
    cat >"$usr/share/tuna-desktop/runa-overrides/applications/gnome-about-panel.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=About
    Comment=View information about your system
    Exec=tuna-settings system about
    Icon=org.gnome.Settings-about-symbolic
    Terminal=false
    Categories=Settings;System;
    Keywords=about;system;hardware;os;version;device;
    OnlyShowIn=Runa;Tuna;GNOME;
    StartupNotify=true
    EOF

    # Optional IBus dictation component
    if [ -f /usr/share/ibus/component/tuna-dictation.xml ]; then
      install -Dm0644 /usr/share/ibus/component/tuna-dictation.xml \
        "$usr/share/ibus/component/tuna-dictation.xml"
    fi

    # Tuna desktop data (icons, greeter/initial-setup metadata, agent-skill)
    if [ -d /usr/share/tuna-desktop ]; then
      cp -a /usr/share/tuna-desktop/. "$usr/share/tuna-desktop/"
    fi

    # Licenses
    for lic in tuna-desktop runa-tuna; do
      if [ -d "/usr/share/licenses/$lic" ]; then
        cp -a "/usr/share/licenses/$lic" "$usr/share/licenses/"
      fi
    done

    # extension-release metadata (no IMAGE_ID/IMAGE_VERSION — those match the HOST os-release)
    cat >"$usr/lib/extension-release.d/extension-release.%{extension}" <<EOF
    ID=%{sysext-id-field}
    ARCHITECTURE=%{sysext-arch}
    SYSEXT_SCOPE=system
    SYSEXT_ID=%{extension}
    SYSEXT_VERSION_ID=%{extension-version}
    EXTENSION_RELOAD_MANAGER=1
    EOF
    if [ '%{sysext-id-field}' != '_any' ]; then
      echo "SYSEXT_LEVEL=%{sysext-level}" >>"$usr/lib/extension-release.d/extension-release.%{extension}"
    fi

    # Safety invariants: never shadow /usr/sbin, /usr/lib/os-release, /etc, or host gschemas
    for forbidden in \
      "$root/etc" \
      "$usr/sbin" \
      "$usr/lib/os-release" \
      "$usr/share/glib-2.0/schemas"
    do
      if [ -e "$forbidden" ]; then
        echo "ERROR: Forbidden path in sysext tree: $forbidden" >&2
        exit 1
      fi
    done

    chmod -R u=rwX,go=rX "$usr"
