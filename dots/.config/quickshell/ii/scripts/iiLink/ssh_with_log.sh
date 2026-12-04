#!/usr/bin/env bash
set -euo pipefail

if [ -n "${II_SSH_LOG:-}" ]; then
    exec ssh -E "$II_SSH_LOG" "$@"
fi
exec ssh "$@"
