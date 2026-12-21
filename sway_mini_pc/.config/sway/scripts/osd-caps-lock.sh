#!/usr/bin/env bash
# Watch Caps Lock LEDs and show the OSD through mako.
set -u

declare -A last=()

while :; do
    changed=0
    state=0
    for file in /sys/class/leds/*::capslock/brightness; do
        [ -r "$file" ] || continue
        value=$(cat "$file" 2>/dev/null) || continue
        if [ -n "${last[$file]+x}" ] && [ "${last[$file]}" != "$value" ]; then
            changed=1
            state="$value"
        fi
        last[$file]="$value"
    done

    if [ "$changed" -eq 1 ]; then
        if [ "$state" = "1" ]; then
            message="ON"
        else
            message="OFF"
        fi
        notify-send -a osd -u low -t 1200 "Caps Lock" "$message"
    fi

    sleep 0.2
done
