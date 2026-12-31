# Working on SimpleSuite

Read README.md, GUIDE.md and CONTRIBUTING.md first. Inspect main and the working tree. Preserve unrelated edits. For maintainer-directed work, push finished changes directly to main. Recheck main before pushing, preserve concurrent edits and verify GitHub Actions. Do not leave finished work on another branch or in an open PR.

- SimplePrint starts in main.swift. Keep the CUPS receiver on loopback port 49371. Never log document contents. Keep display names separate from CUPS IDs.
- SimpleScan starts in SimpleScan.swift. Keep shared queue code in PrinterQueues.swift compatible with both targets. Update build.sh when adding Swift files.
- Test with bash build.sh on macOS. Exercise offline queues, duplicate launches, page selection, scan review and updates. Report hardware tests separately from simulations.
- The Vercel site lives in site/. Keep app previews local and clearly labeled. Check small screens, keyboard navigation and reduced motion.
- Replace CHANGELOG.md with user-facing Markdown bullets for each release. The release workflow selects the version, builds and attests the ZIP and pins the cask. Never hand-edit the cask checksum or skip verification. Use [skip ci] for documentation-only commits.
- Refresh native website screenshots on every app release. Use Refresh native screenshots on main to retry. Keep the five-image validation gate in tests/screenshots.py, use synthetic data only and leave published images intact on failure. Never commit raw desktop captures.
