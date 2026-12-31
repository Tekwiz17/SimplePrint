# SimplePrint security and permissions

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

[Uninstall and remove the virtual printer](README.md#update-or-uninstall)
