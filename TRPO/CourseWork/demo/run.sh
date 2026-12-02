#!/usr/bin/env bash
# Однокомандный запуск демо: bash run.sh
set -euo pipefail
cd "$(dirname "$0")"
exec nix-shell shell.nix
