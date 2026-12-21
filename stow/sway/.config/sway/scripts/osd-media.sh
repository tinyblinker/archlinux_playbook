#!/usr/bin/env bash
# Control MPRIS media players and show media info/picture through mako.
set -u

action="${1:-play-pause}"

command -v playerctl >/dev/null 2>&1 || exit 0
playerctl "$action" >/dev/null 2>&1 || exit 0
sleep 0.1

status=$(playerctl status 2>/dev/null || true)
if [ -z "$status" ] || [ "$status" = "Stopped" ]; then
    notify-send -a osd -u low -t 1200 -i media-playback-stop "Media" "Stopped"
    exit 0
fi

title=$(playerctl metadata --format '{{title}}' 2>/dev/null || true)
artist=$(playerctl metadata --format '{{artist}}' 2>/dev/null || true)
album=$(playerctl metadata --format '{{album}}' 2>/dev/null || true)
art=$(playerctl metadata --format '{{mpris:artUrl}}' 2>/dev/null || true)

case "$status" in
    Playing)
        state="Playing"
        fallback_icon="media-playback-start"
        ;;
    Paused)
        state="Paused"
        fallback_icon="media-playback-pause"
        ;;
    *)
        state="$status"
        fallback_icon="audio-x-generic"
        ;;
esac

icon=()
art_path=""
case "$art" in
    file://*)
        art_path="${art#file://}"
        ;;
    http://*|https://*)
        if command -v curl >/dev/null 2>&1; then
            cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/sway-media-art"
            mkdir -p "$cache_dir"
            art_path="$cache_dir/current"
            curl -fsSL --max-time 2 "$art" -o "$art_path" 2>/dev/null || art_path=""
        fi
        ;;
    *)
        art_path="$art"
        ;;
esac

if [ -n "$art_path" ] && [ -f "$art_path" ]; then
    icon=(-i "$art_path")
else
    icon=(-i "$fallback_icon")
fi

body="$artist"
if [ -n "$album" ]; then
    body="${body:+$body - }$album"
fi

notify-send -a osd -u low -t 1800 "${icon[@]}" \
    "Media - $state" "${title:-Unknown title}${body:+$'\n'$body}"
