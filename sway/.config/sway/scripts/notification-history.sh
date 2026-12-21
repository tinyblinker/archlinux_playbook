#!/usr/bin/env bash
# Show mako notification history with fuzzel, then re-show the selected one in mako.
set -u

command -v makoctl >/dev/null 2>&1 || exit 0
command -v fuzzel >/dev/null 2>&1 || exit 0
command -v notify-send >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

python3 - <<'PY'
import json
import subprocess
import sys


def field(entry, *names):
    for name in names:
        value = entry.get(name)
        if value not in (None, ""):
            return value
    return ""


def clean(value):
    return " ".join(str(value).split())


try:
    raw = subprocess.check_output(
        ["makoctl", "history", "-j"],
        text=True,
        stderr=subprocess.DEVNULL,
    )
    entries = json.loads(raw)
except Exception:
    sys.exit(0)

if isinstance(entries, dict):
    for key in ("notifications", "history", "items"):
        if isinstance(entries.get(key), list):
            entries = entries[key]
            break

if not isinstance(entries, list):
    sys.exit(0)

entries = [entry for entry in entries if isinstance(entry, dict)]
if not entries:
    sys.exit(0)

labels = []
for index, entry in enumerate(entries, 1):
    app = clean(field(entry, "app-name", "app_name", "appName"))
    summary = clean(field(entry, "summary", "title"))
    body = clean(field(entry, "body", "message"))
    parts = []
    if app:
        parts.append(f"[{app}]")
    if summary:
        parts.append(summary)
    if body:
        parts.append(f"- {body}")
    label = " ".join(parts) or "(notification)"
    labels.append(f"{index}. {label}")

try:
    result = subprocess.run(
        ["fuzzel", "--dmenu", "--prompt=History > "],
        input="\n".join(labels) + "\n",
        text=True,
        capture_output=True,
    )
except Exception:
    sys.exit(0)

if result.returncode != 0 or not result.stdout.strip():
    sys.exit(0)

try:
    selected = int(result.stdout.strip().split(".", 1)[0]) - 1
except ValueError:
    sys.exit(0)

if selected < 0 or selected >= len(entries):
    sys.exit(0)

entry = entries[selected]
summary = str(field(entry, "summary", "title") or "(no summary)")
body = str(field(entry, "body", "message") or "")
app = str(field(entry, "app-name", "app_name", "appName") or "history")
urgency = str(field(entry, "urgency", "level") or "normal").lower()
if urgency not in ("low", "normal", "critical"):
    urgency = "normal"
icon = str(field(entry, "app-icon", "app_icon", "icon", "icon_name") or "")

command = ["notify-send", "-a", app, "-u", urgency]
if icon:
    command.extend(["-i", icon])
command.extend([summary, body])

subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
PY
