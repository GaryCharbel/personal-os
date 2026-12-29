#!/usr/bin/env bash
# Packages a release build into installers. Run after `flutter build <target>
# --release`. Usage: scripts/package.sh <windows|macos|linux> <version> [outdir]
#
#   windows  Setup.exe (Inno Setup, per-user, no admin) + portable .zip
#   macos    .dmg (drag to Applications) + .zip of the .app
#   linux    .deb (installs to /opt/personal-os) + portable .tar.gz
#
# Every package has the LICENSE.
#
# <version> is the display version (e.g. 0.1.0 or 0.1.0-dev.42). Files are
# named PersonalOS-<version>-<platform>... in [outdir] (default: dist).
set -euo pipefail
cd "$(dirname "$0")/.."

target=${1:?target: windows, macos or linux}
version=${2:?version, e.g. 0.1.0}
out=${3:-dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)
base="PersonalOS-$version"

case "$target" in
  windows)
    src="build/windows/x64/runner/Release"
    [[ -f "$src/personal_os.exe" ]] || { echo "Build first: flutter build windows --release" >&2; exit 1; }
    iscc=$(command -v iscc || command -v ISCC.exe || true)
    for c in "/c/Program Files (x86)/Inno Setup 6/ISCC.exe" "/c/Program Files/Inno Setup 6/ISCC.exe"; do
      [[ -z "$iscc" && -x "$c" ]] && iscc="$c"
    done
    [[ -n "$iscc" ]] || { echo "Inno Setup 6 is required (choco install innosetup)" >&2; exit 1; }
    # Beside the program, in the installer and in the .zip.
    cp LICENSE "$src/LICENSE"
    winsrc=$(cygpath -w "$(pwd)/$src")
    winout=$(cygpath -w "$out")
    # Inno Setup's version field must be numeric: drop any -dev suffix there
    # (the file name keeps the full version).
    # Git Bash would turn the /D switches into paths; keep them as typed.
    MSYS2_ARG_CONV_EXCL="*" "$iscc" /Q "/DAppVersion=${version%%-*}" "/DSourceDir=$winsrc" "/DOutputDir=$winout" \
      "/DOutputName=$base-windows-x64-setup" installer/windows/personal_os.iss
    (cd "$src" && powershell.exe -NoProfile -Command \
      "Compress-Archive -Path * -DestinationPath '$(cygpath -w "$out/$base-windows-x64.zip")' -Force")
    ;;

  macos)
    app="build/macos/Build/Products/Release/personal_os.app"
    [[ -d "$app" ]] || { echo "Build first: flutter build macos --release" >&2; exit 1; }
    stage=$(mktemp -d)
    # The bundle is renamed for people; the bundle id (and data folder) don't
    # depend on its name.
    ditto "$app" "$stage/Personal OS.app"
    # Beside the app, in the .zip and in the .dmg: a file added inside the
    # bundle would break its signature.
    cp LICENSE "$stage/LICENSE"
    ditto -c -k "$stage" "$out/$base-macos.zip"
    ln -s /Applications "$stage/Applications"
    # hdiutil sometimes fails with "Resource busy" on CI machines: retry.
    for attempt in 1 2 3 4 5; do
      hdiutil create -volname "Personal OS" -srcfolder "$stage" -ov -format UDZO \
        "$out/$base-macos.dmg" >/dev/null && break
      [[ $attempt == 5 ]] && { echo "hdiutil create failed 5 times" >&2; exit 1; }
      echo "hdiutil create failed (attempt $attempt), retrying" >&2
      sleep $((attempt * 3))
    done
    rm -rf "$stage"
    ;;

  linux)
    bundle="build/linux/x64/release/bundle"
    [[ -x "$bundle/personal_os" ]] || { echo "Build first: flutter build linux --release" >&2; exit 1; }
    # Beside the program, in the .tar.gz and in the .deb (/opt/personal-os).
    cp LICENSE "$bundle/LICENSE"
    tar -czf "$out/$base-linux-x64.tar.gz" -C "$bundle" .

    # Debian versions sort "~" before a release: 0.1.0~dev.42 < 0.1.0.
    debver=${version/-/\~}
    root=$(mktemp -d)
    mkdir -p "$root/DEBIAN" "$root/opt/personal-os" "$root/usr/bin" \
      "$root/usr/share/applications" "$root/usr/share/pixmaps"
    cp -a "$bundle/." "$root/opt/personal-os/"
    ln -s /opt/personal-os/personal_os "$root/usr/bin/personal-os"
    # Named after the GTK application id, so the running window is matched to
    # its menu entry (icon and dock grouping).
    install -m 644 installer/linux/com.garycharbel.personal_os.desktop \
      "$root/usr/share/applications/"
    install -m 644 assets/brand/icon_1024.png "$root/usr/share/pixmaps/personal-os.png"
    # Where Debian looks for a package's licence.
    install -D -m 644 LICENSE "$root/usr/share/doc/personal-os/copyright"
    size=$(du -sk "$root/opt" | cut -f1)

    # Shared-library dependencies (with minimum versions, e.g. glibc) come from
    # the binaries themselves, so apt refuses a system too old to run them
    # instead of installing something that crashes at launch. The bundle's own
    # libraries (lib/) are private to it.
    shl=$(mktemp -d)
    mkdir -p "$shl/debian"
    printf 'Source: personal-os\n\nPackage: personal-os\nArchitecture: amd64\n' > "$shl/debian/control"
    libdeps=$(cd "$shl" && dpkg-shlibdeps -O --ignore-missing-info \
      -l"$root/opt/personal-os/lib" \
      "$root/opt/personal-os/personal_os" "$root/opt/personal-os/lib/"*.so \
      2>/dev/null | sed -n 's/^shlibs:Depends=//p')
    rm -rf "$shl"
    [[ -n "$libdeps" ]] || { echo "dpkg-shlibdeps found no dependencies" >&2; exit 1; }
    # Desktop integration libraries, listed explicitly as well in case a
    # plugin loads one at runtime instead of linking it (duplicates are fine).
    depends="$libdeps, libayatana-appindicator3-1, libnotify4, libsecret-1-0"
    cat > "$root/DEBIAN/control" <<CONTROL
Package: personal-os
Version: $debver
Section: utils
Priority: optional
Architecture: amd64
Installed-Size: $size
Depends: $depends
Maintainer: GaryCharbel <GaryCharbel@users.noreply.github.com>
Homepage: https://github.com/GaryCharbel/personal-os
Description: Personal OS, a local-first command center for work and life
 Tasks, calendar, reminders, projects, notes and habits in one desktop app.
 Your data stays on this computer.
CONTROL
    dpkg-deb --root-owner-group --build "$root" "$out/$base-linux-x64.deb" >/dev/null
    rm -rf "$root"
    ;;

  *) echo "Unknown target: $target" >&2; exit 1 ;;
esac

ls -la "$out" | grep -F "$base"
