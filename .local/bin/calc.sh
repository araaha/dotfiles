#!/bin/sh
# Calculator that shows the result while typing. Return copies the result.
# Needs libqalculate (qalc), and fuzzel with --live-command.

if ! command -v qalc >/dev/null; then
    notify-send 'Calculator' 'qalc is missing: install libqalculate'
    exit 1
fi

# "unicode off" gives results that can be pasted elsewhere (-2 instead of −2).
# "-m" stops calculations that take too long.
result=$(fuzzel -l 1 -p '󰪚 ' \
    --live-command='qalc -t -m 2000 -s "unicode off" -- "$1" 2>/dev/null') || exit

[ -n "$result" ] && printf '%s' "$result" | wl-copy
