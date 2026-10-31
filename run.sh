#!/bin/sh
# macOS / Linux / Android (Termux) launcher. Usage: ./run.sh [--lan] [--port N] [--out DIR] [--update]
set -e
cd "$(dirname "$0")"
PY=$(command -v python3 || command -v python || true)
if [ -z "$PY" ]; then
  echo "Python 3 is required."
  echo "  macOS:   brew install python ffmpeg deno"
  echo "  Termux:  pkg install python ffmpeg nodejs-lts"
  exit 1
fi
if [ ! -x .venv/bin/python ]; then
  echo "First run: setting up (about 10 MB)..."
  "$PY" -m venv .venv
  .venv/bin/python -m pip install -q --disable-pip-version-check -r requirements.txt
  touch .venv/.last-update
fi
PYTHONPATH="$PWD/src" exec .venv/bin/python -m pullclip.server "$@"
