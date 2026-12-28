# SimplePrint

Local print preview for a single-user Mac running macOS 14 or later. Native Liquid Glass on macOS 26. Experimental.

1. Download SimplePrint.zip from Releases, unzip and move SimplePrint.app to Applications. Builds use ad-hoc signing without notarization. If Gatekeeper blocks the app, review the source and build locally with Xcode 26 using `bash build.sh`, or use Privacy & Security → Open Anyway only if you trust the build.
2. Open the app, choose Add SimplePrint Printer and approve the printer change. Choose a destination and enable Open at login. Close Settings.
3. Print from an app to SimplePrint. Leave all pages and one copy selected. Choose pages and copies in the preview, then Print. Reopen SimplePrint for settings or to remove the printer before deleting the app.

## Two-sided printing

Choose Two-sided under Sides. Auto flips on the long edge for portrait and the short edge for landscape. Advanced → Flip on overrides this for the current job. Page filters use original page numbers before reversing. Collate applies to multiple copies. Quality, collation and duplex depend on printer support.

## How it works

A CUPS PDF pass-through PPD forwards documents to TCP 127.0.0.1 port 49371. The app holds each incoming PDF in memory (128 MiB limit), fits selected pages to the chosen sheet and hands a temporary PDF to lp. The file is removed after submission. No external service. CUPS may spool jobs on disk. Cancel or close discards an incoming job. Check the real queue for delivery status.

Use only on a trusted single-user Mac. The queue is system-wide and the loopback socket is unauthenticated. Other local processes can submit PDFs or receive them if they take the port while the app is closed. Avoid sensitive jobs. Jobs sent while offline may be retried by CUPS. This requires macOS support for custom PPDs. Printer drivers may ignore color, duplex or paper settings. Landscape fits the original content onto a wide sheet without reflow.

## Verification

Every push to main builds both Mac architectures, checks the signature, tests page selection and PDF layout, and publishes a ZIP with SHA-256 checksum. For hardware testing use a three-page PDF from Preview, choose pages 1,3 and check both sheets on a real printer. Repeat with Cancel and confirm no physical job appears. Test login and removal separately.
