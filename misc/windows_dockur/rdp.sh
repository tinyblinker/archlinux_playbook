#!/usr/bin/env bash
set -euo pipefail

password='admin'

printf '%s\n' "$password" |
  sdl-freerdp3 \
    /v:127.0.0.1:3389 \
    /u:Docker \
    /from-stdin:force \
    /auth-pkg-list:!kerberos \
    /cert:tofu \
    /dynamic-resolution
