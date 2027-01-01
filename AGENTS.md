# Working on SimpleSuite

Read README.md, GUIDE.md and CONTRIBUTING.md first. Inspect main and the working tree. Preserve unrelated edits. For maintainer-directed work, push finished changes directly to main. Recheck main before pushing, preserve concurrent edits and verify GitHub Actions. Do not leave finished work on another branch or in an open PR.

- SimplePrint starts in main.swift. Keep the CUPS receiver on loopback port 49371. Never log document contents. Keep display names separate from CUPS IDs.
- SimpleScan starts in SimpleScan.swift. Keep shared queue code in PrinterQueues.swift compatible with both targets. Update build.sh when adding Swift files.
- Test with bash build.sh on macOS. Exercise offline queues, duplicate launches, page selection, scan review and updates. Report hardware tests separately from simulations.
- The Vercel site lives in site/. Keep app previews local and clearly labeled. Check small screens, keyboard navigation and reduced motion.
- Replace CHANGELOG.md with user-facing Markdown bullets for each release. The release workflow selects the version, builds and attests the ZIP and pins the cask. Never hand-edit the cask checksum or skip verification. Use [skip ci] for documentation-only commits.
- Always follow the Dec 31 North Shore workflow below for website screenshots. Refresh on every app release and major UI update.

## Native website screenshots

Use **Refresh native screenshots** on main (macOS 26). Follow the reviewed set in commit 1bc3512, run 53051874879. The workflow registers the disposable SimplePrint queue and runs `bash tests/publish-shots.sh`. Keep the disposable native builds in `tests/screenshots.py`, the same three-page North Shore PDF from `tests/StudioShots.swift` in both apps, and synthetic hardware data. Never commit raw desktop captures or add demo state to shipping apps.

Review the complete validated `native-tour` WebP artifact for clipping, missing content, popovers and consistent pages. The pipeline captures 22 views including the native macOS print panel. Preserve the existing `site/start.webp` byte for byte when refreshing the site. Replace only the other 14 SimplePrint and 7 SimpleScan images listed in `screenshots.py` (including the app editor `print.webp`). Check the staged file list and verify the preserved image against main. Leave the published set intact on any failure. Capture is review-only. Publish reviewed assets only when authorized.
