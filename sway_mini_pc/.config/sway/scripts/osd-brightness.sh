#!/usr/bin/env bash
# Adjust screen brightness and show the OSD through mako.
set -u

delta="${1:-+3}"

command -v brightnessctl >/dev/null 2>&1 || exit 0

case "$delta" in
    +[0-9]%|-[0-9]%|+[0-9]|-[0-9]) ;;
    *)
        echo "usage: $0 <+3|-3>" >&2
        exit 1
        ;;
esac

brightnessctl set "${delta}%" >/dev/null 2>&1 || exit 0
pct=$(brightnessctl -m 2>/dev/null | cut -d, -f4 | tr -d '%')
pct=${pct:-0}

notify-send -a osd -u low -t 1200 -h "int:value:${pct}" "Brightness" "${pct}%"
