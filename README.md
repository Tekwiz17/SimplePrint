# SimplePrint

Remove blank pages, reorder a PDF and see exactly how many sheets you’ll use before printing on your Mac.

![Select and rotate pages in SimplePrint’s print preview](site/SimplePrint.gif)

[Watch the full demo](https://simplesuite-apps.vercel.app/simpleprint#film-title) · [Compare print settings with macOS](https://simplesuite-apps.vercel.app/simpleprint#comparison)

**SimpleScan** is included. Scan, crop and combine pages into a searchable PDF on your Mac. With a compatible scanner, you can skip opening HP Smart or a Canon scanning utility.

**[Download SimplePrint.zip](https://github.com/Tekwiz17/SimplePrint/releases/latest/download/SimplePrint.zip)** · [Release notes](https://github.com/Tekwiz17/SimplePrint/releases/latest) · [User guide](GUIDE.md) · [App screenshots](https://simplesuite-apps.vercel.app)

macOS 14 or later · Apple silicon and Intel · Free and open source

## Install

### Direct download

1. Download **SimplePrint.zip** above. Keep the original ZIP if you want to [verify the build](SECURITY.md#verify-the-download).
2. Unzip it and move **SimplePrint.app** to **Applications**. SimpleScan is included.
3. Open SimplePrint. If macOS blocks it because the developer is unidentified, review the [security notes](SECURITY.md) before continuing.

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

SimplePrint is open source and isn’t notarized by Apple. macOS asks for admin approval to set up the printer. Use it on a trusted Mac. CUPS can spool documents to disk.

[Verify your download](SECURITY.md#verify-the-download) · [Permissions, setup commands and local receiver safeguards](SECURITY.md)

## Print with SimplePrint

1. Press **⌘P** in any app. Choose **SimplePrint**, leave **All pages** and **1 copy** selected, then click **Print**.
2. In the preview, choose your physical printer. Select, rotate or reorder pages and check the sheet count.
3. Click **Print** to send the job, or press **⌘S** to save a PDF.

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
