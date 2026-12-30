# SimplePrint

A local print preview for macOS 14 and later. Choose SimplePrint in any app’s print dialog, review the document, then send it straight to an installed printer. SimplePrint runs in the background without a menu bar or Dock icon. Open it from Applications for Settings.

[Download the latest Mac app](https://github.com/Tekwiz17/SimplePrint/releases/latest/download/SimplePrint.zip) · [Releases](https://github.com/Tekwiz17/SimplePrint/releases)

## Install

macOS 14 or later · Apple silicon and Intel · SimpleScan included

### Homebrew

Review the [cask](Casks/simpleprint.rb) before installing. Homebrew checks the ZIP against the pinned SHA-256. The postflight step runs `/usr/bin/xattr -cr` only on the installed app bundle. This removes **all** extended attributes throughout that bundle, including quarantine, so the usual downloaded-app warning may be skipped. Use direct download if you want to keep that check.

```sh
brew tap tekwiz17/simpleprint https://github.com/Tekwiz17/SimplePrint
brew install --cask tekwiz17/simpleprint/simpleprint
```

For updates, quit both apps and run `brew update` followed by `brew upgrade --cask tekwiz17/simpleprint/simpleprint`.

### Direct download

1. Download [SimplePrint.zip](https://github.com/Tekwiz17/SimplePrint/releases/latest/download/SimplePrint.zip). Keep the ZIP intact for verification below.
2. After checking the build, unzip it and move **SimplePrint.app** to **Applications**.
3. Open the app. If blocked because the developer is unidentified, use **System Settings → Privacy & Security → Open Anyway** only if you trust the build. Alternatively, after verification, this one-time command clears quarantine and all other extended attributes inside that app. Stop if verification fails or macOS reports malware.

```sh
/usr/bin/xattr -cr /Applications/SimplePrint.app
```

### First launch

In **General**, click **Set Up SimplePrint**. Choose your physical printer and enable **Open at login** if you want the receiver to start automatically. Use **Open SimpleScan** once to install the managed companion in `~/Applications`.

## Security, Permissions & Why It’s Not Notarized

SimplePrint is free and open source. [Apple Developer Program membership](https://developer.apple.com/programs/enroll/) normally costs US$99 per year and includes access to Developer ID signing. This project uses ad-hoc signing and does not submit builds to Apple for notarization.

### Verify a release

Starting with v0.4.14, the [release workflow](.github/workflows/release.yml) checks out the source on a fresh GitHub-hosted macOS runner, builds and tests both apps using [build.sh](build.sh), then signs a GitHub build provenance attestation for the exact **SimplePrint.zip** before publishing. The workflow takes no locally compiled app as input. Older releases lack this attestation.

With a current [GitHub CLI](https://cli.github.com/) signed in via `gh auth login`, run this from the folder containing the original ZIP.

```sh
gh attestation verify SimplePrint.zip --repo Tekwiz17/SimplePrint \
  --signer-workflow Tekwiz17/SimplePrint/.github/workflows/release.yml \
  --deny-self-hosted-runners
```

Check the reported source commit against the release tag. A successful check links the archive to the workflow and source. It cannot guarantee harmless code or replace Apple’s malware checks. Review the source and dependencies or [build locally](#build) if you prefer. The in-app updater checks the GitHub asset digest and app signatures separately. It does not run this CLI check.

**Local documents.** Use a trusted single-user Mac. The queue sends documents to an unauthenticated local socket. Read [Privacy and removal](#privacy-and-removal) before printing sensitive files.

### Administrator approval

The virtual printer is a system-wide CUPS queue. [Settings.swift](Settings.swift) builds the arguments and [PrinterManager.swift](PrinterManager.swift) uses `/usr/bin/osascript` with administrator privileges. macOS handles your password. Approval is normally needed once for setup. Removing the queue, changing its definition or installing drivers may require separate approval. Ordinary printing needs no administrator password.

These are the Terminal equivalents for the standard installation path. **The app runs setup for you.** Don’t run setup over an unrelated queue named SimplePrint.

```sh
sudo /usr/sbin/lpadmin -p SimplePrint -E -D SimplePrint -v 'socket://127.0.0.1:49371/?waiteof=false' -P '/Applications/SimplePrint.app/Contents/Resources/SimplePrint.ppd' -o printer-is-shared=false
```

When the bundled printer definition changes, SimplePrint first tries updating without elevation. If necessary it requests approval for the equivalent of this command.

```sh
sudo /usr/sbin/lpadmin -p SimplePrint -P '/Applications/SimplePrint.app/Contents/Resources/SimplePrint.ppd'
```

### Uninstall

Finish pending jobs, turn off **Open at login**, then select **General → Manage → Remove SimplePrint Printer**. If the app is already gone, remove just its queue with this command.

```sh
sudo /usr/sbin/lpadmin -x SimplePrint
```

Quit both apps. Run `brew uninstall --cask tekwiz17/simpleprint/simpleprint` for Homebrew, or move SimplePrint.app to the Trash for a direct install. Remove the managed `~/Applications/SimpleScan.app` if installed. Keep your originals in `~/Pictures/SimpleScan`. Physical printer queues remain intact.

**Updating** · For direct installations, choose Settings → Updates → Check Now. Install & Restart requires a writable app folder. Close print panels first. The updater checks the GitHub asset SHA-256, app identifier, version and ad-hoc signature. It trusts the GitHub repository and does not independently authenticate the publisher. The updater keeps a temporary rollback copy during installation and clears older updater-created app copies on launch. Enable daily background checks to see a banner in Settings. On launch SimplePrint checks the bundled printer definition and refreshes its existing queue in place when needed. If approval is required, reopen Settings and use Update printer definition. macOS may cache the icon.

## SimplePrint

In **My Printers**, choose **Merge** if a USB and network queue belong to the same device. This groups them only inside SimplePrint. Choose the connection in the print panel or expand the printer and choose **Separate printers**.

### Print a document

Press **⌘P**, select **SimplePrint**, leave all pages and one copy selected, then click **Print**. The preview opens as the document arrives. Choose a destination, check the sheet count and click **Print** again. Cancel discards the job.

| Control | What it does |
| --- | --- |
| Destination | Lists installed queues with their configured names and reported status. Refresh to check again. Offline queues can be selected but cannot print. |
| Pages | All, odd, even or a custom range such as 1–3, 5. Numbers refer to the incoming PDF. |
| Copies | Type 1–99 or use the minus and plus buttons. |
| Layout and color | Portrait or landscape, color or black and white. |
| Sides | Two-sided defaults to long-edge binding in portrait and short-edge in landscape. Override it under Advanced. |
| Preview | Scroll for a temporary page indicator. The sheet estimate includes copies, page layout and duplex. |

Choose headers and footers in the originating app’s print dialog when available. SimplePrint preserves them as part of the page.

#### Export and printer details

Click the export icon or press **⌘S** to save the preview as a PDF without selecting a printer. The file contains one set of formatted pages. Copies and duplex apply to printing. Black and white exports use grayscale images at 216 dpi, so text in those exports is not selectable.

Click **ⓘ** beside Destination to see the queue, connection, model, status and reported supplies. Refresh from the printer chooser.

#### Edit pages

Click **Edit pages** to open the thumbnail strip. Click a thumbnail to include or exclude that original page. Drag it onto another thumbnail to move it to that position. The arrow buttons undo and redo up to 30 recent edits. Reset clears manual changes and can itself be undone. Choosing a different Pages mode clears manual overrides. Reverse page order applies after these edits.

**Skip blank pages** scans locally when enabled. The scan keeps pages with text, annotations or visible marks. Check the thumbnails before printing, especially for faint scans and intentional blank backs. Click a skipped page to restore it.

**Save ink** lightens the output with a 22% white overlay. This affects text and images. Actual ink savings depend on the driver and media.

**⌘,** opens Settings without closing the job. While the panel is open, printer status refreshes every five seconds. Supply levels appear when provided by the queue.

#### Advanced

- **Paper size** includes Letter, Legal, Tabloid, Executive, Statement, A3–A6, ISO and JIS B5, 4 × 6, 5 × 7, 8 × 10, and #10, DL and C5 envelopes. Dimensions appear below the picker. When the driver lists recognized sizes, other catalog sizes are grouped for PDF export only.
- **Search and favorites** — Click Paper size and search by name or dimensions such as `4x6`. Star a row to keep it at the top. **Custom Size** saves a name and dimensions for the selected queue. Use the short side first and switch Layout for landscape. Right-click a saved size to remove it. Custom printing requires a driver that advertises variable paper sizes. Check the printer’s physical limits.
- **Paper tray** selects where the printer draws paper. Printer default leaves the choice to the driver. The menu only lists sources the selected queue reports. The output tray controls where finished sheets land.
- **Pages per sheet** places 1, 2, 4, 6, 9 or 16 pages on each printed side. Two-sided printing doubles the capacity.
- **Scale** adjusts each page from 10% to 200% of its fitted size. Fit restores 100%. Enlarging can crop content.
- **Quality** offers printer default, draft, normal and high.
- **Reverse page order** and **Collate copies** control output order.

### Printer status

In General choose **Preferred printer**, including offline queues, or **None**. My Printers expands to show supplies reported by macOS. Offline levels may be stale. Network includes Ethernet and Wi-Fi. The connection switch appears only for two queues with matching model and serial evidence. Keep the connection you want selected before printing.

### Page layout

In **Advanced → Sheet margins**, choose a uniform inset or adjust each edge from 0 to 2 inches. Insets apply around the full sheet before pages are arranged. The source PDF keeps its own whitespace. Margins are saved in presets. Older presets use zero added margin.

Use **Edit pages** to rotate individual originals in quarter turns. Rotations follow the page through reordering, can be undone and stay with the current document.

Above 100% scale, SimplePrint samples the parts of each PDF page outside its layout cell for visible content. **Fit** restores 100%. Quick Print stops if this check flags clipping. The check is approximate and does not measure a physical printer’s unprintable edges.

### Presets and Quick Print

In a print window, choose **Presets → Save Current Settings**. Presets capture paper, layout, color, scale, pages per sheet, ink saving, quality, duplex and binding. Select a name to preview it, or **Quick Print to Selected Printer → Print with …** to send immediately. Both paths retain this job’s copies, range, exclusions, blank pages setting, ordering and collation. Applying a preset resets driver-specific options.

In **Settings → Presets**, assign a default to each printer. A named assignment wins over remembered settings, then General supplies the fallback. Export All saves a JSON file without documents, queue identifiers or printer assignments. Import skips identical entries and rejects conflicting names or invalid files without partial changes.

### Settings

Open SimplePrint or press **⌘,** from a print job. General controls the virtual printer, login and defaults. Remember print settings saves the last successful submission separately for each printer. General lets you choose a preferred queue without changing the Mac’s default.

Add Printer discovers Bonjour IPP printers and USB devices that macOS exposes through CUPS. Allow local network access when requested. Select a trusted network printer or enter its IP address or full IPP URL. Confirm to install a system-wide IPP Everywhere queue. A bare address uses /ipp/print. USB setup lets you choose among matching installed drivers. SimplePrint checks the driver and the USB connection again before installation. Drivers shows the model and driver information reported by existing queues. Diagnostics checks the local receiver and pending job counts. Updates checks the public GitHub release feed on demand. Daily checks are opt-in and run only while SimplePrint is open.

### Settings shortcuts

Choose **Presets → New Preset** to save settings without opening a document. Assign a preset to a printer below the list. In **Drivers**, select an installed model or **Find a Driver by Model**. AirPrint usually needs no additional software.

### Connection diagnostics

Choose **Check Connection** in My Printers or Diagnostics. For USB, SimplePrint compares the configured address with devices macOS reports. For supported network queues it attempts a TCP connection to the configured printer service for up to five seconds without sending a print job. A response confirms port reachability only.

For a paused queue or one rejecting jobs, **Resume Queue** asks before enabling printing and accepting new jobs. Waiting jobs from any user can start. The app rechecks the destination first. If the PDF receiver failed, use **Restart PDF Receiver** in Diagnostics. No queue is deleted or redirected.

### Queue controls and test page

Open **My Printers → Manage Queue & Test Page**. The list refreshes every three seconds while open and shows only your active jobs. Hold a waiting job or release a held one. Cancel targets a single job and asks for confirmation. Pages already sent to the printer may still print.

**Print test page** asks before sending one sheet with color patches, grayscale, fine lines and text. It scales to your default paper size. This is a general print check, not a manufacturer nozzle test. Status depends on the queue and printer driver.

### Printer-specific options

Open Advanced after choosing a destination. SimplePrint reads the installed queue’s supported paper types, paper sources, output trays, resolution, toner saving and driver quality. Tray choices stay with each destination for the current job. Quick Print uses the printer’s default tray. The driver determines which combinations work.

In Add Printer, network queues default to IPP Everywhere. USB preselects a single installed model match. Choose Installed Model lets you search drivers on this Mac for USB, discovered network printers or manual IP addresses. Check the model before confirming.

**Drivers → Import Custom Driver** saves a named, uncompressed .ppd with optional manufacturer and model. Only import trusted self-contained printer descriptions. Files referring to external filters or software may be rejected. Use the official installer for those. Importing saves the file locally. Select it when adding a queue to apply it system-wide. Removing the library copy does not remove an existing queue.

### Checking driver updates

In **Settings → Drivers**, Check for Updates queries macOS Software Update once and compares the result with recognized installed printers. Optional daily checks run when you open Drivers. The catalog matches reported model names, device IDs and Bonjour metadata. Conflicting matches require manual selection. An installed match means a driver is available locally, not necessarily active on the queue. Manufacturer-wide offers may cover other models. Review the package before installing.

### Driver library

The catalog recognizes 83 models. This is a recognition list, not a guarantee of driver availability. Drivers checks installed matches locally. From Add Printer, use Find Driver to open the matching record and Check for Driver to look for Apple packages. The print driver catalog contains model metadata. Checking lists Apple Software Update offers and local CUPS drivers. Install requests approval for one matching printer package only. A manufacturer package can cover several models. Availability depends on macOS and the printer. For a standalone vendor driver, expand **Manufacturer package**. Provide the manufacturer’s direct HTTPS PKG or DMG URL or select an existing file. SimplePrint does not fetch a vendor package until you request it. Links must stay on supported manufacturer domains. A DMG must contain a single top-level flat PKG. The app checks the installer signature, publisher name, macOS install assessment and printer payload before offering installation. The administrator step compares the staged copy’s SHA-256 with the reviewed package. Check the vendor’s terms, model and OS support before confirming. Signed packages may include additional components or scripts. There is no automatic model-to-download mapping. Unrecognized signers, setup apps and unsupported package formats are rejected. For USB, return to Add Printer after installation.

## SimpleScan (included)

Pick a ready scanner or select your printer under **Set up from SimplePrint**. A print queue alone does not confirm scanner support. For USB, wake the scanner and choose the macOS device. For network printers check the local address and click **Connect**. Open **Connection options** to choose a specific method. Selected Samsung-based Samsung, Dell and Xerox scanners can try the beta Xerox MFP backend over TCP. Other models can use AirScan, WSD or macOS where supported.

Drag the crop handles to resize, drag inside to reposition, then choose **Apply Crop**.

1. Install **SimplePrint.app** from SimplePrint.zip. From SimplePrint Settings, click **Open SimpleScan** (⇧⌘S). The first click sets up the bundled scanner in **~/Applications** for your account and launches it. No second download.
2. Connect by USB or join the same network and allow Local Network access. SimpleScan checks SimplePrint’s printers for scan support and also finds nearby scanners. **Auto-connect** selects a single scanner on first use and remembers your choice. If several appear, click the one you want. Use **Change** or **Change Scanner** to switch or turn off auto-connect.
3. Scan a page, check the preview and click **Add Page**. Originals stay in **Pictures/SimpleScan**. The folder button opens that folder. **Add PDF or Image** appears in Review after the first page.
4. In **Review**, drag pages into order, crop or rotate a page, or remove it. Use **Scan Another Page** to return to the scanner. If a scan returns several pages, **Add All** accepts the remaining previews in order.
5. Save with **Save PDF** (⌘S). **New Document** (⌘N) starts another PDF with the current scanner and asks about unsaved edits first.

**Undo and redo** — Use the toolbar arrows (⌘Z and ⇧⌘Z) for up to 30 recent edits, including imports and page removal. Undoing an addition removes it from the document. Redo restores it. Original files stay on disk. Starting a new document clears the history.

After setup you can quit SimplePrint and launch SimpleScan from Finder (Go → Go to Folder → `~/Applications`), Spotlight, Launchpad where available, or Apps on macOS 26. To keep it in the Dock, Control-click its running icon and choose **Options → Keep in Dock**. Indexing can take time.

**Upgrading from 0.4.1** — Quit the old standalone SimpleScan and move it out of Applications to avoid duplicate results. Remove any old Dock shortcut and pin the new one. SimplePrint never replaces an unmanaged copy in ~/Applications. Quit SimpleScan before updating SimplePrint. The built-in updater checks the managed copy before restarting. When you replace SimplePrint manually, open the new copy to refresh SimpleScan. If SimpleScan is running, the refresh waits until it quits while SimplePrint is open. Moving SimplePrint does not change SimpleScan’s path. Older copies of SimplePrint from v0.4.3 onward skip downgrades. To restore a deleted copy, click **Open SimpleScan** again.

**Epson and Canon network scanning (beta)** — Discovery starts automatically. If it misses your scanner, click **Other Scanner…**, enter its local IPv4 address and choose Epson or Canon. Quit other scanning apps before trying. These modes use the bundled SANE epson2, epsonds and pixma drivers independently of AirScan, WSD and Image Capture. Support depends on the device firmware and enabled network services. A print driver does not add scanner support. The default scanner settings remain available if the driver doesn’t list individual choices. Originals are saved as TIFF in Pictures/SimpleScan. Only use trusted local networks.

**Direct scanning (beta)** — Select a discovered scanner or use **Other Scanner…** with a private IPv4 address, .local hostname or full service URL. Auto tries eSCL, WSD, then manufacturer drivers. Choose WSD explicitly to skip AirScan. Discovery depends on the device and network. If WSD discovery fails, use the scanner’s full WS-Scan service URL. Use only trusted local networks, as some devices send scans over plain HTTP. Native macOS drivers remain available for USB and other scanners.

Scan once, check the preview, then choose Add Page. Crop changes the PDF crop box and does not redact underlying content. Retake Page returns to scan setup. Discard removes the preview but leaves the original in Pictures/SimpleScan. Add PDF or Image is available only in Review. Direct mode requests one image at a time, preferring a flatbed. Auto Rotate estimates text orientation locally. Hardware support varies. Check the saved PDF before removing originals.

## Troubleshooting

Open SimplePrint again for Settings. If the preview never opens, check that the app is running and the virtual queue is resumed. The app needs macOS support for custom PPDs. Printer status comes from CUPS and can lag a disconnected device. The selected queue’s driver determines support for color, quality, collation and duplex. Check the real printer queue for delivery.

## Privacy and removal

Use on a trusted single-user Mac. The system-wide printer sends PDFs to an unauthenticated socket on 127.0.0.1 port 49371. Other local processes can submit jobs or receive them if they take the port while the app is closed. Avoid sensitive documents. The receiver accepts up to 128 MiB. SimplePrint deletes its temporary output after submission. CUPS may spool documents to disk.

See [Uninstall](#uninstall) for queue and app removal.

## Startup timing

SimplePrint prepares a spare window in memory and reuses incoming PDFs for unchanged portrait Letter jobs. Search Console for “SimplePrint connection to panel” to see the interval from the local connection to showing the window. This excludes time in the originating app and CUPS before the connection, and the remaining preview work.

## Build

With Xcode 26 selected and CMake and pkg-config available, run `bash build.sh` from the repository root. Each push to main builds both architectures, verifies the signature, runs PDF and printer tests and publishes a ZIP and SHA-256 checksum.

## License

Copyright © 2026 Tekwiz17. SimplePrint is distributed under the [GNU Affero General Public License, version 3 only](LICENSE) (AGPL-3.0-only), without warranty. Each release includes the corresponding source code.

## Scanner dependencies

The separate scanimage executable uses SANE backends 1.4.0 and libjpeg-turbo 3.2.2. The build downloads checksum-pinned sources and builds both architectures locally on GitHub Actions. No Homebrew installation is required on the user's Mac. Corresponding upstream source archives are included in ScannerSources.zip on the release page, with build instructions in scanner-build.sh. See SimpleScan.app/Contents/Resources/ScannerLicenses for third-party notices. This software is based in part on the work of the Independent JPEG Group.

In SimpleScan, **Find Edges** suggests a crop on your Mac. Adjust the handles before applying. In Save PDF, enable **Make text searchable on this Mac** to request OCR. Results depend on scan quality. Cropping does not redact content.
