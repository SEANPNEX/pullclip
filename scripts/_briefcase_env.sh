# Sourced by the build scripts: make a private venv with Briefcase in .buildenv (once).
PY=$(command -v python3 || command -v python)
if [ ! -x .buildenv/bin/briefcase ]; then
  echo "Setting up build tools in .buildenv..."
  "$PY" -m venv .buildenv
  .buildenv/bin/python -m pip install -q --disable-pip-version-check briefcase
fi
BRIEFCASE=.buildenv/bin/briefcase
