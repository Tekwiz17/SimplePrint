# SimplePrint

Preview a print job, rearrange pages and choose a printer in one window. Use the included **SimpleScan** app to scan, crop and combine pages into a searchable PDF.

**[Download SimplePrint.zip](https://github.com/Tekwiz17/SimplePrint/releases/latest/download/SimplePrint.zip)** · [Release notes](https://github.com/Tekwiz17/SimplePrint/releases/latest) · [User guide](GUIDE.md) · [App screenshots](https://simplesuite-apps.vercel.app)

macOS 14 or later · Apple silicon and Intel · Free and open source

## Install

### Direct download

1. Download **SimplePrint.zip** above. Keep the original ZIP if you want to [verify the build](#verify-the-download).
2. Unzip it and move **SimplePrint.app** to **Applications**. SimpleScan is included.
3. Open SimplePrint. If macOS blocks it because the developer is unidentified, review the [security notes](#security-and-permissions) before continuing.

### Homebrew

The [cask](Casks/simpleprint.rb) checks the ZIP’s SHA-256 and automatically clears extended attributes, including quarantine, from the installed app. Choose direct download to keep the usual macOS warning.

```sh
brew tap tekwiz17/simpleprint https://github.com/Tekwiz17/SimplePrint
brew install --cask tekwiz17/simpleprint/simpleprint
```

### First launch

Open **General → Set Up SimplePrint** and approve the administrator prompt. Choose your preferred printer. The receiver starts on demand while you’re signed in. **Open at login** is optional for the settings app and its background update checks.

SimplePrint runs in the background without a Dock or menu bar icon. Reopen it from Applications to change settings.

## Security and permissions

**Why it’s not notarized.** [Apple Developer Program membership](https://developer.apple.com/programs/enroll/) normally costs US$99 per year. This free project uses ad-hoc signing without Apple notarization.

**What needs permission.** macOS asks for administrator approval to add the system-wide virtual printer. Updating or removing it may prompt again. Everyday printing needs no administrator password.

**Local print receiver.** Setup installs `~/Library/LaunchAgents/com.tekwiz17.SimplePrint.plist` for your account. While the agent is loaded, macOS reserves `127.0.0.1:49371` even when the app is closed. The existing CUPS socket queue is unchanged. The reservation does not cover logout, a disabled agent, or a port already held by another process.

**Who can submit.** Before reading PDF bytes, the receiver checks the matching TCP client socket. It accepts UID 0 (root), UID 26 (_lp), or your account. It uses process descriptors when accessible and otherwise checks the kernel’s TCP socket owner. Unknown owners are rejected. The agent hands the accepted descriptor to SimplePrint over a private same-user channel.

**Privacy.** This is not proof that CUPS sent a job. Any program running as an allowed account can submit one, and the queue is system-wide. Use a trusted single-user Mac. **CUPS may spool documents to disk.** Avoid sensitive documents, especially when another user is signed in or the receiver is unavailable.

### Verify the download

Starting with v0.4.14, [GitHub Actions](.github/workflows/release.yml) builds and tests both apps on a fresh GitHub-hosted Mac and signs a provenance attestation for the ZIP. With the [GitHub CLI](https://cli.github.com/) installed and signed in, run this beside the original download.

```sh
gh attestation verify SimplePrint.zip --repo Tekwiz17/SimplePrint \
  --signer-workflow Tekwiz17/SimplePrint/.github/workflows/release.yml \
  --deny-self-hosted-runners
```

Compare the source commit with the release tag. This verifies where the ZIP came from. It cannot guarantee that the code is safe. You can also [build from source](GUIDE.md#build).

<details>
<summary>macOS blocked the app. How do I open it?</summary>

If you trust the verified download, use **System Settings → Privacy & Security → Open Anyway**. Stop if verification fails or macOS reports malware.

Alternatively, this one-time command removes **all extended attributes**, including quarantine, from the app and its contents.

```sh
/usr/bin/xattr -cr /Applications/SimplePrint.app
```

</details>

<details>
<summary>What commands does printer setup run?</summary>

The virtual printer is a system-wide CUPS queue. [Settings.swift](Settings.swift) builds the arguments and [PrinterManager.swift](PrinterManager.swift) uses `/usr/bin/osascript` with administrator privileges. macOS handles your password. Approval is normally needed once for setup. Removing the queue, changing its definition or installing drivers may require separate approval. Ordinary printing needs no administrator password.

These are the Terminal equivalents for the standard installation path. **The app runs setup for you.** Don’t run setup over an unrelated queue named SimplePrint.

```sh
sudo /usr/sbin/lpadmin -p SimplePrint -E -D SimplePrint -v 'socket://127.0.0.1:49371/?waiteof=false&snmp=false' -P '/Applications/SimplePrint.app/Contents/Resources/SimplePrint.ppd' -o printer-is-shared=false
```

SimplePrint upgrades its original virtual queue automatically. It skips the status query for the local receiver. Physical printer status and ink reporting stay unchanged. If macOS requires approval, the app requests it during setup or a foreground update.

```sh
sudo /usr/sbin/lpadmin -p SimplePrint -v 'socket://127.0.0.1:49371/?waiteof=false&snmp=false'
```

When the bundled printer definition changes, the update also includes the definition file.

```sh
sudo /usr/sbin/lpadmin -p SimplePrint -v 'socket://127.0.0.1:49371/?waiteof=false&snmp=false' -P '/Applications/SimplePrint.app/Contents/Resources/SimplePrint.ppd'
```

</details>

## Print with SimplePrint

1. Press **⌘P** in any app. Choose **SimplePrint**, leave **All pages** and **1 copy** selected, then click **Print**.
2. In the preview, choose your physical printer. Select, rotate or reorder pages and check the sheet count.
3. Click **Print** to send the job, or press **⌘S** to save a PDF.

<details>
<summary>Watch SimplePrint skip a blank page and preview a print job (33 seconds)</summary>

![A four-page sample travel guide opens in SimplePrint. Skip blank pages removes one page before printing.](site/SimplePrint.gif)

[Watch with playback controls](https://simplesuite-apps.vercel.app/simpleprint#film-title)

</details>

[Paper sizes and trays](GUIDE.md#advanced) · [Presets and Quick Print](GUIDE.md#presets-and-quick-print) · [Printer setup and drivers](GUIDE.md#driver-library)

## Scan with SimpleScan

1. In SimplePrint Settings, click **Open SimpleScan** (⇧⌘S). After the first launch, you can open it independently from Finder or pin it to the Dock.
2. Choose a scanner or select **Set up from SimplePrint**. For Wi-Fi, join the same network and allow Local Network access.
3. Click **Scan**, review the page, then click **Add Page**. Use **Scan Another Page** to continue.
4. Choose **Save PDF** (⌘S). Enable **Make text searchable on this Mac** if you want to search the scanned text.

Originals stay in `~/Pictures/SimpleScan`. Cropping changes the visible area and does not redact content.

[Scanner connections and editing](GUIDE.md#simplescan) · [Troubleshooting](GUIDE.md#troubleshooting)

## Update or uninstall

Quit SimpleScan and finish open print jobs first.

- **Direct download** — Open **Settings → Updates → Check Now**.
- **Homebrew** — Run `brew update && brew upgrade --cask tekwiz17/simpleprint/simpleprint`.

<details>
<summary>Remove the virtual printer and uninstall both apps</summary>

Finish pending jobs, turn off **Open at login**, then select **General → Manage → Remove SimplePrint Printer**. This removes the queue, boots out the agent and deletes its plist. Do this before deleting the app. If the app is already gone, run these commands from the account that set it up. Only remove the queue if it belongs to SimplePrint.

```sh
sudo /usr/sbin/lpadmin -x SimplePrint
/bin/launchctl bootout "gui/$(id -u)/com.tekwiz17.SimplePrint"
rm -f "$HOME/Library/LaunchAgents/com.tekwiz17.SimplePrint.plist"
```

Quit both apps. Run `brew uninstall --cask tekwiz17/simpleprint/simpleprint` for Homebrew, or move SimplePrint.app to the Trash for a direct install. Remove the managed `~/Applications/SimpleScan.app` if installed. Keep your originals in `~/Pictures/SimpleScan`. Physical printer queues remain intact.

</details>

## More information

[Full user guide and troubleshooting](GUIDE.md) · [Contribute](CONTRIBUTING.md) · [Agent instructions](AGENTS.md)

## License

[AGPL-3.0-only](LICENSE) · [Source builds and scanner dependencies](GUIDE.md#build)

