# Contributing to SimpleSuite

1. Check [open issues](https://github.com/Tekwiz17/SimplePrint/issues) and discuss large changes first.
2. Fork the repository, clone your fork and start a branch from the latest main.

```sh
git switch main
git pull --ff-only
git switch -c fix/printer-selection
```

3. Keep changes focused. Update [the guide](GUIDE.md) for changes in behavior. Suggest a short release-note bullet in your PR.
4. Follow the [build instructions](GUIDE.md#build) and run `bash build.sh` on macOS. For site changes, preview the site on desktop and mobile. If you cannot run a check, say so.
5. Review your diff, stage only your changes, commit and push.

```sh
git diff --check
git add -p
git commit -m "Explain the change"
git push -u origin HEAD
```

Open a pull request against **Tekwiz17/SimplePrint → main**. Explain the issue, what changed, how to reproduce it and how you tested it. Include screenshots for UI changes. Remove personal documents, printer serial numbers and network addresses from reports. Maintainers handle releases.
