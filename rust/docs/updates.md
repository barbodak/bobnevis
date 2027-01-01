# Shipping a Bobnevis update

The current desktop builds are manual previews. GitHub hosts the downloads. Pushing source to `main` runs tests only. There is no background updater or release publishing job.

## Each time you ship

1. Pick a version. The current Rust preview is `0.1.0`. Use `0.1.1` for a bug fix or `0.2.0` for a feature. Update both Cargo manifests, refresh both lockfiles, set `CFBundleShortVersionString` in `desktop/Info.plist` and increment the numeric `CFBundleVersion` for every Mac build.
2. Review and commit the source, including the packaging files. Build all targets from that same commit. Start from the `rust` directory and follow the [Mac](../README.md), [Windows](../windows/README.md) and [Linux](../linux/README.md) instructions. Keep each release's output in a fresh directory. Do not mix in stale installers.
3. Before public distribution, sign and test on each target OS. Check a fresh install and an upgrade from the previous release using a copy of a test library. Verify recording, transcription, playback, export, settings and reopening saved sheets. Retain the previous installers and back up the library with the app fully quit before testing any database migration.
4. Create a version tag on that commit and push it with the reviewed source. Create a [draft GitHub Release](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository) for the tag. Attach the final files, checksums, release notes, and architecture and OS requirements. Mark test releases as prereleases. Publish only after checking the downloads. A broken public build gets a new patch release.
5. For stable releases keep the asset names consistent. GitHub supports [links to the latest release assets](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases). For previews share the specific release page. These links only work after the corresponding assets are published and require repository access.

| Platform | Suggested asset name | How users update today |
|---|---|---|
| Windows x64 | `Bobnevis-Windows-x64.zip` | Quit, extract the **whole** ZIP into a fresh folder and update any shortcuts to the new EXE. |
| Linux x86-64 | `Bobnevis-x86_64.AppImage` | Quit, replace the AppImage at the same path and run `chmod +x Bobnevis-x86_64.AppImage`. |
| Mac Apple silicon | `Bobnevis-macOS-arm64.dmg` | Quit from the menu bar, open the disk image and replace the app bundle at the same path. Use a consistent signing identity and bundle ID. |

Make the checksums after signing and packaging. From the directory containing the three final assets on a Mac, run

```sh
shasum -a 256 Bobnevis-Windows-x64.zip Bobnevis-x86_64.AppImage Bobnevis-macOS-arm64.dmg > SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

Default data folders are separate from these downloads. Keep `%LOCALAPPDATA%\Bobnevis Rust` on Windows, `$XDG_DATA_HOME/bobnevis-rust` (usually `~/.local/share/bobnevis-rust`) on Linux and `~/Library/Application Support/Bobnevis Rust` on Mac. Preserve any custom `BOBNEVIS_DATA` location and imported media. A rollback after a schema change may need the matching backup.

## Reducing work for users

Start with an in-app **Check for Updates** action that compares the installed version with the latest stable release, displays the changes and opens the correct download. Keep it optional for offline users. Never interrupt a recording, dictation or export. Use a signed update channel before allowing the app to install downloaded code.

- **Windows** — For a managed installation, offer a signed MSIX with a stable publisher and package identity. Configure [App Installer update checks](https://learn.microsoft.com/en-us/windows/msix/app-installer/update-settings). Provide a one-time migration from the portable folder and test library access under the packaged identity.
- **Linux** — Build the AppImage with embedded update information, publish its matching `.zsync` file and integrate [AppImageUpdate](https://docs.appimage.org/packaging-guide/optional/updates.html). The current packaging script has no embedded update information. Keep full downloads for fallback.
- **macOS** — Use Developer ID signing, notarization and [Sparkle](https://sparkle-project.org/documentation/) with a signed appcast update workflow. Protect the private signing keys. Ad hoc re-signing during development can require new permission approvals.
