#!/usr/bin/env bash
# Control PipeWire/WirePlumber volume and show the OSD through mako.
set -u

action="${1:-raise}"
step=3

case "$action" in
    mic-mute)
        target="@DEFAULT_AUDIO_SOURCE@"
        wpctl set-mute "$target" toggle >/dev/null 2>&1 || exit 0
        state=$(wpctl get-volume "$target" 2>/dev/null || true)
        title="Microphone"
        if [[ "$state" == *MUTED* ]]; then
            body="Muted"
            value=0
        else
            body="Unmuted"
            value=100
        fi
        ;;
    raise|lower|mute)
        target="@DEFAULT_AUDIO_SINK@"
        case "$action" in
            raise) wpctl set-volume "$target" "${step}%+" >/dev/null 2>&1 || exit 0 ;;
            lower) wpctl set-volume "$target" "${step}%-" >/dev/null 2>&1 || exit 0 ;;
            mute)  wpctl set-mute "$target" toggle >/dev/null 2>&1 || exit 0 ;;
        esac
        state=$(wpctl get-volume "$target" 2>/dev/null || true)
        value=$(awk '{printf "%d", $2 * 100}' <<< "$state")
        value=${value:-0}
        title="Volume"
        if [[ "$state" == *MUTED* ]]; then
            body="Muted"
        else
            body="${value}%"
        fi
        ;;
    *)
        echo "usage: $0 raise|lower|mute|mic-mute" >&2
        exit 1
        ;;
esac

notify-send -a osd -u low -t 1200 -h "int:value:${value}" "$title" "$body"
