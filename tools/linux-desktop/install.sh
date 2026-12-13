#!/usr/bin/env bash
# Put TyDE in the desktop's menu and its "Open With" lists.
#
#   tools/linux-desktop/install.sh                  # from the repository, or the release archive
#   tools/linux-desktop/install.sh --binary ~/bin/tyde
#   tools/linux-desktop/install.sh --prefix /usr/local/share   # system-wide, needs root
#   tools/linux-desktop/install.sh --uninstall
#
# A Linux desktop finds an application through a .desktop file in the XDG data directories,
# and its icon in the icon theme, by the `Icon=` name in that file. The task bar ties a running
# window to the entry by matching its Wayland app_id (or X11 WM_CLASS) against
# `StartupWMClass`, which TyDE sets to "tyde".
#
# The binary is copied to ~/.local/bin (or <prefix>/../bin with --prefix) unless --binary
# names one to use where it is, and the entry is written with the binary's absolute path, so
# it works whether or not that folder is on PATH. Everything else lands under the XDG data
# directory, ~/.local/share by default, which needs no root. Icons are installed when the
# source has an icons/hicolor tree; TyDE has no icon yet, so the entry falls back to the
# desktop's generic one. The entry is only offered for .typ files and folders: nothing is made
# the default handler.
set -euo pipefail

user_prefix=${XDG_DATA_HOME:-$HOME/.local/share}
prefix=$user_prefix
binary=
uninstall=false

while [ $# -gt 0 ]; do
  case $1 in
    --uninstall) uninstall=true ;;
    --binary) binary=${2:?--binary needs a path}; shift ;;
    --prefix) prefix=${2:?--prefix needs a directory}; shift ;;
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}" | cut -c3-; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
desktop="$prefix/applications/tyde.desktop"
icons="$prefix/icons/hicolor"
# ~/.local/share -> ~/.local/bin, /usr/local/share -> /usr/local/bin.
bindir="$(dirname "$prefix")/bin"

# Refresh whatever caches this desktop keeps. Both are best-effort: a missing tool means the
# desktop reads the directories directly, and GNOME and KDE both notice the new files anyway.
refresh() {
  command -v update-desktop-database >/dev/null 2>&1 &&
    update-desktop-database "$prefix/applications" 2>/dev/null || true
  if [ -d "$icons" ]; then
    command -v gtk-update-icon-cache >/dev/null 2>&1 &&
      gtk-update-icon-cache -qtf "$icons" 2>/dev/null || true
  fi
  refresh_plasma
}

# Plasma keeps every icon it has drawn in a cache keyed by the icon's name, and an icon file
# replaced under the same name is not noticed until the cache is dropped and KIconLoader is
# told. The cache and the session are the calling user's, so a system-wide install leaves
# them alone.
refresh_plasma() {
  [ "$prefix" = "$user_prefix" ] || return 0
  case ${XDG_CURRENT_DESKTOP:-} in *KDE*) ;; *) [ -n "${KDE_FULL_SESSION:-}" ] || return 0 ;; esac
  rm -f "${XDG_CACHE_HOME:-$HOME/.cache}/icon-cache.kcache"
  command -v kbuildsycoca6 >/dev/null 2>&1 && kbuildsycoca6 >/dev/null 2>&1 || true
  command -v dbus-send >/dev/null 2>&1 || return 0
  # One signal per KIconLoader group: Desktop, Toolbar, MainToolbar, Small, Panel, Dialog.
  for group in 0 1 2 3 4 5; do
    dbus-send --session --type=signal /KIconLoader org.kde.KIconLoader.iconChanged \
      "int32:$group" 2>/dev/null || true
  done
}

if $uninstall; then
  # The binary only when the entry points at the copy this script makes in $bindir; one
  # passed with --binary from anywhere else is the user's and stays.
  removed=$desktop
  if [ -f "$desktop" ] && grep -qxF "Exec=$bindir/tyde %f" "$desktop"; then
    rm -f "$bindir/tyde"
    removed="$removed and $bindir/tyde"
  fi
  rm -f "$desktop"
  # Only the files this script wrote, so an icon theme of the user's own is left alone.
  find "$icons" -name tyde.png -path '*/apps/*' -delete 2>/dev/null || true
  rm -f "$icons/scalable/apps/tyde.svg"
  refresh
  echo "removed $removed"
  exit 0
fi

# Two layouts: the repository, and the release archive, where install.sh, tyde.desktop and
# the binary sit side by side.
if [ -f "$here/../../crates/tyde/resources/linux/tyde.desktop" ]; then
  source_dir=$(cd "$here/../../crates/tyde/resources/linux" && pwd)
  built="$here/../../target/release/tyde"
elif [ -f "$here/tyde.desktop" ]; then
  source_dir=$here
  built="$here/tyde"
else
  echo "cannot find tyde.desktop next to $here or in the repository" >&2
  exit 1
fi

# The binary: the one passed, else the archive's or the repository's release build, copied
# into $bindir so the entry keeps working after the archive or the build is cleaned away.
if [ -n "$binary" ]; then
  binary=$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")
  [ -x "$binary" ] || { echo "$binary is not executable" >&2; exit 1; }
elif [ -x "$built" ]; then
  mkdir -p "$bindir"
  install -m 755 "$built" "$bindir/tyde"
  binary="$bindir/tyde"
else
  echo "no tyde binary found (looked for $built); build one with" >&2
  echo "  cargo build --release -p tyde, or pass --binary <path>" >&2
  exit 1
fi

mkdir -p "$prefix/applications"
# A path with a space in it has to be quoted for the Exec key, and Exec is the only key that
# changes, so the rest of the entry is copied through untouched.
exec_line="Exec=$binary %f"
case $binary in *[[:space:]]*) exec_line="Exec=\"$binary\" %f" ;; esac
sed "s|^Exec=.*|$exec_line|" "$source_dir/tyde.desktop" > "$desktop"

if [ -d "$source_dir/icons/hicolor" ]; then
  mkdir -p "$icons"
  cp -r "$source_dir/icons/hicolor/." "$icons/"
  icon_note="icons under $icons"
else
  icon_note="no icon (TyDE has none yet): the desktop shows its generic one"
fi

refresh
echo "installed $desktop"
echo "  Exec=$binary"
echo "  $icon_note"
if [ "$binary" = "$bindir/tyde" ]; then
  case ":$PATH:" in
    *":$bindir:"*) ;;
    *) echo "  $bindir is not on PATH: the menu works, a terminal needs the full path" ;;
  esac
fi
