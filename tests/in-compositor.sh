#!/bin/sh
# orbylis-keep-file: runs a GTK program in a headless compositor of its own, apart from the running session
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -m 700 "$dir/run"
export XDG_RUNTIME_DIR="$dir/run" HOME="$dir" GSETTINGS_BACKEND=memory LC_ALL=C.UTF-8 GDK_DEBUG=no-portals
unset WAYLAND_DISPLAY DISPLAY DBUS_SESSION_BUS_ADDRESS
# mutter's own status is not the program's, so that is kept in a file
dbus-run-session -- mutter --headless --wayland --no-x11 --virtual-monitor 1280x800 --wayland-display splash-test -- \
    sh -c 'export GDK_BACKEND=wayland WAYLAND_DISPLAY="$XDG_RUNTIME_DIR/splash-test"; "$@"; echo $? > "$HOME/status"' \
    sh "$@" 2>"$dir/log"
[ -f "$dir/status" ] || { cat "$dir/log" >&2; exit 99; }
[ "$(cat "$dir/status")" = 0 ] || cat "$dir/log" >&2
exit "$(cat "$dir/status")"
