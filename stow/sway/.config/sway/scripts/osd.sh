#!/usr/bin/env bash
# Unified OSD helper: brightness, volume, microphone, media, Caps Lock.
set -u

osd_id_file="${XDG_RUNTIME_DIR:-/tmp}/sway-osd.id"

show_osd() {
    local summary="$1" body="$2" icon="${3:-}" timeout="${4:-1200}" hint="${5:-}"
    local replace_id=0 id
    local -a args=(-a osd -u low -t "$timeout" -p)

    if [ -r "$osd_id_file" ]; then
        replace_id=$(cat "$osd_id_file" 2>/dev/null || true)
        case "$replace_id" in
            ''|*[!0-9]*) replace_id=0 ;;
        esac
    fi
    args+=(-r "$replace_id")

    [ -n "$icon" ] && args+=(-i "$icon")
    [ -n "$hint" ] && args+=(-h "$hint")

    id=$(notify-send "${args[@]}" "$summary" "$body" 2>/dev/null) || return 0
    [ -n "$id" ] && printf '%s\n' "$id" > "$osd_id_file"
}

adjust_brightness() {
    local delta="${1:-+3}" pct

    command -v brightnessctl >/dev/null 2>&1 || exit 0
    case "$delta" in
        +[0-9]%|-[0-9]%|+[0-9]|-[0-9]) ;;
        *)
            echo "usage: $0 brightness <+3|-3>" >&2
            exit 1
            ;;
    esac

    brightnessctl set -- "${delta}%" >/dev/null 2>&1 || exit 0
    pct=$(brightnessctl -m 2>/dev/null | cut -d, -f4 | tr -d '%')
    pct=${pct:-0}
    show_osd "Brightness" "${pct}%" "" 1200 "int:value:${pct}"
}

adjust_volume() {
    local action="${1:-raise}" target state value title body

    command -v wpctl >/dev/null 2>&1 || exit 0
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
                raise) wpctl set-volume "$target" "3%+" >/dev/null 2>&1 || exit 0 ;;
                lower) wpctl set-volume "$target" "3%-" >/dev/null 2>&1 || exit 0 ;;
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
            echo "usage: $0 volume <raise|lower|mute>" >&2
            exit 1
            ;;
    esac

    show_osd "$title" "$body" "" 1200 "int:value:${value}"
}

media_control() {
    local action="${1:-play-pause}" status title artist album art state icon
    local art_path="" remote_art="" cache_dir body text

    command -v playerctl >/dev/null 2>&1 || exit 0
    if ! playerctl "$action" >/dev/null 2>&1; then
        if [ -z "$(playerctl -l 2>/dev/null)" ]; then
            show_osd "Media" "No media player" "media-playback-stop" 1200
        fi
        return 0
    fi
    sleep 0.1

    status=$(playerctl status 2>/dev/null || true)
    if [ -z "$status" ] || [ "$status" = "Stopped" ]; then
        show_osd "Media" "Stopped" "media-playback-stop" 1200
        return 0
    fi

    title=$(playerctl metadata --format '{{title}}' 2>/dev/null || true)
    artist=$(playerctl metadata --format '{{artist}}' 2>/dev/null || true)
    album=$(playerctl metadata --format '{{album}}' 2>/dev/null || true)
    art=$(playerctl metadata --format '{{mpris:artUrl}}' 2>/dev/null || true)

    case "$status" in
        Playing)
            state="Playing"
            icon="media-playback-start"
            ;;
        Paused)
            state="Paused"
            icon="media-playback-pause"
            ;;
        *)
            state="$status"
            icon="audio-x-generic"
            ;;
    esac

    case "$art" in
        file://*)
            art_path="${art#file://}"
            ;;
        http://*|https://*)
            remote_art="$art"
            ;;
        *)
            art_path="$art"
            ;;
    esac

    if [ -n "$art_path" ] && [ -f "$art_path" ]; then
        icon="$art_path"
    fi

    body="$artist"
    if [ -n "$album" ]; then
        body="${body:+$body - }$album"
    fi
    text="${title:-Unknown title}${body:+$'\n'$body}"

    show_osd "Media - $state" "$text" "$icon" 1800

    if [ -n "$remote_art" ] && command -v curl >/dev/null 2>&1; then
        cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/sway-media-art"
        mkdir -p "$cache_dir"
        art_path="$cache_dir/current"
        if curl -fsSL --connect-timeout 1 --max-time 1 "$remote_art" -o "$art_path" 2>/dev/null; then
            show_osd "Media - $state" "$text" "$art_path" 1800
        fi
    fi
}

watch_capslock() {
    declare -A last=()
    local file value changed state message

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
            show_osd "Caps Lock" "$message" "" 1200
        fi

        sleep 0.2
    done
}

case "${1:-}" in
    brightness)
        shift
        adjust_brightness "$@"
        ;;
    volume)
        shift
        adjust_volume "${1:-raise}"
        ;;
    mic-mute)
        adjust_volume mic-mute
        ;;
    media)
        shift
        media_control "${1:-play-pause}"
        ;;
    capslock-watch)
        watch_capslock
        ;;
    *)
        echo "usage: $0 {brightness <+3|-3>|volume <raise|lower|mute>|mic-mute|media <play-pause|previous|next|stop>|capslock-watch}" >&2
        exit 1
        ;;
esac
