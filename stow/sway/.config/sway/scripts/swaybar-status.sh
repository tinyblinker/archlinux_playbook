#!/usr/bin/env bash
# Minimal swaybar status command (i3bar JSON protocol):
# power profile, CPU/RAM, volume/mic, time, and sleep inhibitor (click to toggle).
set -u

pid_file="${XDG_RUNTIME_DIR:-/tmp}/swaybar-sleep-inhibitor.pid"

inhibitor_active() {
    [ -f "$pid_file" ] || return 1
    local pid
    pid=$(cat "$pid_file" 2>/dev/null) || return 1
    kill -0 "$pid" 2>/dev/null
}

toggle_inhibitor() {
    if inhibitor_active; then
        local pid
        pid=$(cat "$pid_file" 2>/dev/null || true)
        if [ -n "$pid" ]; then
            pkill -TERM -P "$pid" 2>/dev/null || true
            kill -TERM "$pid" 2>/dev/null || true
        fi
        rm -f "$pid_file"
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

cpu_sample() {
    awk '/^cpu / {
        total = $2 + $3 + $4 + $5 + $6 + $7 + $8 + $9
        idle = $5 + $6
        printf "%d %d", total, idle
    }' /proc/stat
}

memory_usage() {
    awk '/^MemTotal:/ { total = $2 } /^MemAvailable:/ { available = $2 }
        END {
            if (total > 0) printf "%d", (total - available) * 100 / total
            else printf "0"
        }' /proc/meminfo
}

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

read -r prev_total prev_idle <<< "$(cpu_sample)"
prev_total=${prev_total:-0}
prev_idle=${prev_idle:-0}
reader_pid=""

cleanup() {
    [ -n "$reader_pid" ] && kill "$reader_pid" 2>/dev/null || true
    if inhibitor_active; then
        local pid
        pid=$(cat "$pid_file" 2>/dev/null || true)
        if [ -n "$pid" ]; then
            pkill -TERM -P "$pid" 2>/dev/null || true
            kill -TERM "$pid" 2>/dev/null || true
        fi
        rm -f "$pid_file"
    fi
}
trap cleanup EXIT
trap "exit 0" TERM INT

(
    while IFS= read -r event; do
        case "$event" in
            *'"name":"inhibitor"'*) toggle_inhibitor ;;
            *'"name":"power"'*)     cycle_power_profile ;;
            *'"name":"cpu"'*|*'"name":"memory"'*)
                alacritty -e btop >/dev/null 2>&1 &
                ;;
        esac
    done
) &
reader_pid=$!

printf '{"version":1,"click_events":true}\n[\n'

while :; do
    sleep 1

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

    profile=$(powerprofilesctl get 2>/dev/null || true)
    case "$profile" in
        performance) profile_label="PERF" ;;
        balanced)    profile_label="BAL" ;;
        power-saver) profile_label="ECO" ;;
        *)           profile_label="${profile:-N/A}" ;;
    esac

    if inhibitor_active; then
        sleep_label="SLEEP:ON"
    else
        sleep_label="SLEEP:OFF"
    fi

    printf '[{"name":"power","full_text":"PPD:%s"},{"name":"cpu","full_text":"CPU:%s%%"},{"name":"memory","full_text":"RAM:%s%%"},{"name":"volume","full_text":"VOL:%s"},{"name":"mic","full_text":"MIC:%s"},{"name":"time","full_text":"%s"},{"name":"inhibitor","full_text":"%s"}],\n' \
        "$profile_label" "$cpu" "$ram" "$volume" "$mic" "$(date +%H:%M)" "$sleep_label"
done
