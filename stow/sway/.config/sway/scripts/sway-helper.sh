#!/usr/bin/env bash
# Small helper for sway and swaybar.
#
# Commands:
#   session    Run sway, then stop the sway systemd user target.
#   pre-start  Copy display variables to systemd and start session targets.
#   osd ...    Show on-screen display for brightness, volume, media, Caps Lock.
#   bar        Print the swaybar status line as i3bar JSON.
set -u

# --- Session ---

# Run sway as the login session.
run_session() {
    sway
    # The sway session is over, so stop its systemd target.
    systemctl --user stop sway-session.target
}

# --- Pre-start ---

# Give systemd and D-Bus the display variables from sway.
sync_environment() {
    systemctl --user set-environment XDG_CURRENT_DESKTOP=sway
    systemctl --user import-environment \
        DISPLAY SWAYSOCK WAYLAND_DISPLAY XDG_CURRENT_DESKTOP

    # Also tell D-Bus about the display variables.
    if command -v dbus-update-activation-environment >/dev/null 2>&1; then
        dbus-update-activation-environment --systemd \
            DISPLAY SWAYSOCK XDG_CURRENT_DESKTOP=sway WAYLAND_DISPLAY
    fi

    systemctl --user start sway-session.target
    systemctl --user start sway-xdg-autostart.target
}

# --- On-screen display (OSD) ---

osd_id_file="${XDG_RUNTIME_DIR:-/tmp}/sway-osd.id"

# Show a short notification. Replace the last OSD if it still exists.
show_osd() {
    local summary="$1" body="$2" icon="${3:-}" timeout="${4:-1200}" hint="${5:-}"
    local replace_id=0 id
    local -a args=(-a osd -u low -t "$timeout" -p)

    # Read the last notification id, and keep it only if it is a number.
    if [ -r "$osd_id_file" ]; then
        read -r replace_id < "$osd_id_file" || replace_id=0
        [[ "$replace_id" =~ ^[0-9]+$ ]] || replace_id=0
    fi
    args+=(-r "$replace_id")

    [ -n "$icon" ] && args+=(-i "$icon")
    [ -n "$hint" ] && args+=(-h "$hint")

    id=$(notify-send "${args[@]}" "$summary" "$body" 2>/dev/null) || return 0
    [ -n "$id" ] && printf '%s\n' "$id" > "$osd_id_file"
}

# Change the screen brightness and show the new level.
adjust_brightness() {
    local delta="${1:-+3}" pct

    command -v brightnessctl >/dev/null 2>&1 || return 0
    if [[ ! "$delta" =~ ^[+-][0-9]+%?$ ]]; then
        echo "usage: $0 osd brightness <+3|-3>" >&2
        return 1
    fi

    brightnessctl set -- "${delta}%" >/dev/null 2>&1 || return 0
    pct=$(brightnessctl -m 2>/dev/null | cut -d, -f4 | tr -d '%')
    pct=${pct:-0}
    show_osd "Brightness" "${pct}%" "" 1200 "int:value:${pct}"
}

# Change the volume, or toggle the microphone mute, and show the result.
adjust_volume() {
    local action="${1:-raise}" target state value title body

    command -v wpctl >/dev/null 2>&1 || return 0

    case "$action" in
        mic-mute)
            target="@DEFAULT_AUDIO_SOURCE@"
            wpctl set-mute "$target" toggle >/dev/null 2>&1 || return 0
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
                raise) wpctl set-volume "$target" "3%+" ;;
                lower) wpctl set-volume "$target" "3%-" ;;
                mute)  wpctl set-mute "$target" toggle ;;
            esac >/dev/null 2>&1 || return 0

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
            echo "usage: $0 osd volume <raise|lower|mute>" >&2
            return 1
            ;;
    esac

    show_osd "$title" "$body" "" 1200 "int:value:${value}"
}

# Control the media player and show what is playing.
media_control() {
    local action="${1:-play-pause}" status title artist album art state icon
    local art_path="" remote_art="" cache_dir body text

    command -v playerctl >/dev/null 2>&1 || return 0

    if ! playerctl "$action" >/dev/null 2>&1; then
        # Only warn when there is no player at all.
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

    # Pick a short state name and a fallback icon.
    if [ "$status" = "Playing" ]; then
        state="Playing"
        icon="media-playback-start"
    elif [ "$status" = "Paused" ]; then
        state="Paused"
        icon="media-playback-pause"
    else
        state="$status"
        icon="audio-x-generic"
    fi

    # Art can be a local file, a file:// URL, or a remote URL.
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
    [ -n "$album" ] && body="${body:+$body - }$album"
    text="${title:-Unknown title}${body:+$'\n'$body}"

    show_osd "Media - $state" "$text" "$icon" 1800

    # For remote art, try a fast download to the cache, then show it.
    if [ -n "$remote_art" ] && command -v curl >/dev/null 2>&1; then
        cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/sway-media-art"
        mkdir -p "$cache_dir"
        art_path="$cache_dir/current"
        if curl -fsSL --connect-timeout 1 --max-time 1 "$remote_art" -o "$art_path" 2>/dev/null; then
            show_osd "Media - $state" "$text" "$art_path" 1800
        fi
    fi
}

# Watch the Caps Lock LED files and show when the state changes.
watch_capslock() {
    local -A last=()
    local file value changed state message

    while :; do
        changed=0
        state=0

        for file in /sys/class/leds/*::capslock/brightness; do
            [ -r "$file" ] || continue
            read -r value < "$file" 2>/dev/null || continue

            # Notify only after we have seen a change from the old value.
            if [[ -n "${last[$file]+x}" && "${last[$file]}" != "$value" ]]; then
                changed=1
                state="$value"
            fi
            last["$file"]="$value"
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

# Run one OSD action from the command line.
run_osd() {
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
            echo "usage: $0 osd {brightness <+3|-3>|volume <raise|lower|mute>|mic-mute|media <play-pause|previous|next|stop>|capslock-watch}" >&2
            return 1
            ;;
    esac
}

# --- Swaybar status ---

pid_file="${XDG_RUNTIME_DIR:-/tmp}/swaybar-sleep-inhibitor.pid"
reader_pid=""

# Check if the sleep inhibitor process is still running.
inhibitor_active() {
    [ -f "$pid_file" ] || return 1
    local pid
    pid=$(cat "$pid_file" 2>/dev/null) || return 1
    kill -0 "$pid" 2>/dev/null
}

# Stop the sleep inhibitor and remove its pid file.
stop_inhibitor() {
    local pid
    pid=$(cat "$pid_file" 2>/dev/null || true)
    if [ -n "$pid" ]; then
        pkill -TERM -P "$pid" 2>/dev/null || true
        kill -TERM "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
}

# Turn the sleep inhibitor on or off.
toggle_inhibitor() {
    if inhibitor_active; then
        stop_inhibitor
    else
        systemd-inhibit \
            --what=idle:sleep \
            --who=swaybar \
            --why="Sleep inhibitor enabled from swaybar" \
            --mode=block \
            sleep infinity >/dev/null 2>&1 &
        echo "$!" > "$pid_file"
    fi
}

# Switch to the next power profile.
cycle_power_profile() {
    local current next
    current=$(powerprofilesctl get 2>/dev/null || true)
    case "$current" in
        performance) next="balanced" ;;
        balanced)    next="power-saver" ;;
        *)           next="performance" ;;
    esac
    powerprofilesctl set "$next" >/dev/null 2>&1 || true
}

# Read total and idle CPU time from /proc/stat.
cpu_sample() {
    awk '/^cpu / {
        total = $2 + $3 + $4 + $5 + $6 + $7 + $8 + $9
        idle = $5 + $6
        printf "%d %d", total, idle
    }' /proc/stat
}

# Read the memory usage percentage from /proc/meminfo.
memory_usage() {
    awk '/^MemTotal:/ { total = $2 }
         /^MemAvailable:/ { available = $2 }
         END {
             if (total > 0) printf "%d", (total - available) * 100 / total
             else printf "0"
         }' /proc/meminfo
}

# Show the volume level, or MUTE when muted.
volume_status() {
    local state value
    command -v wpctl >/dev/null 2>&1 || { printf 'N/A'; return; }
    state=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null) || { printf 'N/A'; return; }

    if [[ "$state" == *MUTED* ]]; then
        printf 'MUTE'
        return
    fi

    value=$(awk '{printf "%d", $2 * 100}' <<< "$state")
    printf '%s%%' "${value:-0}"
}

# Show the microphone state, ON or OFF.
mic_status() {
    local state
    command -v wpctl >/dev/null 2>&1 || { printf 'N/A'; return; }
    state=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) || { printf 'N/A'; return; }

    if [[ "$state" == *MUTED* ]]; then
        printf 'OFF'
    else
        printf 'ON'
    fi
}

# Clean up background helpers when the bar stops.
bar_cleanup() {
    [ -n "$reader_pid" ] && kill "$reader_pid" 2>/dev/null || true
    if inhibitor_active; then
        stop_inhibitor
    fi
}

# Print the swaybar status forever.
run_bar() {
    local prev_total prev_idle total idle delta_total delta_idle cpu ram
    local volume mic profile profile_label inhibit_label

    read -r prev_total prev_idle <<< "$(cpu_sample)"
    prev_total=${prev_total:-0}
    prev_idle=${prev_idle:-0}

    trap bar_cleanup EXIT
    trap "exit 0" TERM INT

    # Swaybar sends click events as JSON on stdin.
    # Read them in the background and run the matching action.
    (
        while IFS= read -r event; do
            # Example: {"name": "inhibitor", ...}
            if [[ "$event" =~ \"name\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
                case "${BASH_REMATCH[1]}" in
                    inhibitor) toggle_inhibitor ;;
                    power)     cycle_power_profile ;;
                esac
            fi
        done
    ) <&0 &
    reader_pid=$!

    printf '{"version":1,"click_events":true}\n[\n'

    while :; do
        sleep 1

        # CPU usage since the last sample.
        read -r total idle <<< "$(cpu_sample)"
        delta_total=$((total - prev_total))
        delta_idle=$((idle - prev_idle))
        if [ "$delta_total" -gt 0 ]; then
            cpu=$(((delta_total - delta_idle) * 100 / delta_total))
        else
            cpu=0
        fi
        prev_total=$total
        prev_idle=$idle

        ram=$(memory_usage)
        volume=$(volume_status)
        mic=$(mic_status)

        # Short names for the power profiles.
        profile=$(powerprofilesctl get 2>/dev/null || true)
        case "$profile" in
            performance) profile_label="PERF" ;;
            balanced)    profile_label="BAL" ;;
            power-saver) profile_label="ECO" ;;
            *)           profile_label="${profile:-N/A}" ;;
        esac

        if inhibitor_active; then
            inhibit_label="INHI_SLEEP:ON"
        else
            inhibit_label="INHI_SLEEP:OFF"
        fi

        # Blocks with a name are clickable. CPU and RAM have no name.
        printf '[{"name":"power","full_text":"PPD:%s"},{"full_text":"CPU:%s%%"},{"full_text":"RAM:%s%%"},{"name":"volume","full_text":"VOL:%s"},{"name":"mic","full_text":"MIC:%s"},{"name":"time","full_text":"%s"},{"name":"inhibitor","full_text":"%s"}],\n' \
            "$profile_label" "$cpu" "$ram" "$volume" "$mic" "$(date +%H:%M)" "$inhibit_label"
    done
}

# --- Main ---

case "${1:-}" in
    session)
        run_session
        ;;
    pre-start)
        sync_environment
        ;;
    osd)
        shift
        run_osd "$@"
        ;;
    bar)
        run_bar
        ;;
    *)
        echo "usage: $0 {session|pre-start|osd <action>|bar}" >&2
        exit 1
        ;;
esac
