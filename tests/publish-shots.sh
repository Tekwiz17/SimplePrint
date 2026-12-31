#!/bin/bash
set -euo pipefail
python3 -m venv "$RUNNER_TEMP/shot-tools"
"$RUNNER_TEMP/shot-tools/bin/python" -m pip install --quiet --only-binary=:all: 'Pillow==12.3.0'
"$RUNNER_TEMP/shot-tools/bin/python" tests/screenshots.py
gh auth setup-git
git fetch --no-tags origin main
# Keep unrelated docs, cask and workflow changes. Never replace a newer UI or tour.
git diff --exit-code "$GITHUB_SHA" FETCH_HEAD -- . ':!Casks/simpleprint.rb' ':!*.md' ':!.github/workflows/*' > /dev/null
dest="$RUNNER_TEMP/screens"
git worktree add --detach "$dest" FETCH_HEAD
for shot in $(PYTHONPATH=tests "$RUNNER_TEMP/shot-tools/bin/python" -c 'from screenshots import names; print(*names)'); do
  cp "site/$shot.webp" "$dest/site/$shot.webp"
  git -C "$dest" add "site/$shot.webp"
done
if git -C "$dest" diff --cached --quiet; then exit 0; fi
git -C "$dest" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m "Refresh verified native app screenshots for ${GITHUB_SHA:0:7}"
git -C "$dest" push origin HEAD:main
