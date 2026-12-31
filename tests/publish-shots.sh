#!/bin/bash
set -euo pipefail
python3 -m venv "$RUNNER_TEMP/shot-tools"
"$RUNNER_TEMP/shot-tools/bin/python" -m pip install --quiet --only-binary=:all: 'Pillow==12.3.0'
"$RUNNER_TEMP/shot-tools/bin/python" tests/screenshots.py
# Only reviewed, complete sets may be copied into the public tour.
mkdir -p "$RUNNER_TEMP/tour"
for shot in $(PYTHONPATH=tests "$RUNNER_TEMP/shot-tools/bin/python" -c 'from screenshots import names; print(*names)'); do
  cp "site/$shot.webp" "$RUNNER_TEMP/tour/"
done
