# Plugin Vault

<p align="center"><img src="Resources/icon.png" width="180" alt="Plugin Vault"></p>

**Plugin Vault** — an audio plugin manager for macOS: finds every VST, VST3, AU and AAX plugin on your machine, shows where it lives, and lets you disable, delete or move it to an external drive.

Written in Swift (AppKit), no third-party dependencies and no shell scripts: scanning, metadata, moving, enabling and deleting plugins are implemented natively. Works with Logic Pro, GarageBand and any DAW that scans the standard macOS plugin folders.

Requires **macOS 11 (Big Sur) or later**. Universal binary: Apple Silicon and Intel.

[Русская версия](README.md)

## Download

Get the ready build from **[Releases](../../releases)** (`PluginVault-<version>.zip`). Unpack and run — no installation needed.

## Features

- **Whole-Mac scanning** — fast Spotlight search (a few seconds) or a full disk walk that finds everything, including folders excluded from the index.
- **Grouping** — by category (effect, instrument, MIDI), format (AU, VST3, VST, AAX) and vendor.
- **Plugin card** — version, bundle ID, architecture, size, modification date, full path, "Reveal in Finder".
- **Enable / disable** — the switch moves a plugin into a hidden folder and back. No password needed.
- **Duplicate finder** — the same plugin installed in several formats.
- **Broken links** — if the external drive is unplugged or renamed, dangling plugins are highlighted in red.
- **Change history** — the "Changes" filter shows what appeared, was updated or disappeared since the last launch.
- **Export to CSV**.
- **Remove all traces** — the ✨ button next to the trash: for the selected vendor it finds plugins in every format, caches, settings, presets, receipts, LaunchServices records, activation files, shell history, `.DS_Store` and installers. It shows a preview with sizes, moves everything to the Trash (system files with an administrator password) and verifies that nothing is left.
- **Move VST3/VST to an external drive** — with automatic replacement by symlinks.

## Updates

On launch the app checks the latest GitHub release. If a newer version is available, a banner **"Update available …"** and a dialog with an **"Update"** button appear: the app downloads the archive, replaces itself and restarts. You can also check manually with the down-arrow button on the toolbar.

**Update signature:** the update archive is signed with Ed25519. The app embeds the public key (`Resources/UpdatePublicKey.txt`) and refuses an archive without a valid signature. The private key stays local in `.signing/ed25519_private.b64` and is never committed. The new `.app` code signature is also validated with `SecStaticCodeCheckValidity`.

**Developer ID and notarization:** if a `Developer ID Application` certificate is present, `build.sh` signs with it. Set `NOTARY_PROFILE` for `notarytool` to notarize in `release.sh`. Without a certificate the build remains ad-hoc, and Gatekeeper will warn on other Macs.

**How to publish an update:**

1. Bump the version in `build.sh` (or pass it to the script).
2. Create a release with the app archive:
   ```bash
   GITHUB_TOKEN=your_token ./release.sh 1.5.0 "Plugin Vault 1.5" "What's new"
   ```
3. Everything else is automatic: the next launch sees the tag `v1.5.0` and offers the update.

The version in `Info.plist` (`CFBundleShortVersionString`) must match the release tag, otherwise the app will offer the update again. `release.sh` does this automatically.

## Custom vendor logos

The app draws tiles with brand initials. To use real logos, put `Vendor Name.png` into the logos folder (the "Логотипы" button at the bottom of the list), e.g. `Native Instruments.png`.

Brand logos are trademarks, so they are not bundled with the app.

## Important: AU plugins cannot live on an external drive

Audio Unit (`.component`) bundles **do not work through symlinks** — macOS simply does not register them and Logic will not see them. Verified experimentally: a real folder registers instantly, a symlink never does.

| Format | Where it may live |
|---|---|
| AU (`.component`) | internal disk only |
| VST3 / VST | external drive via symlink |
| AAX | internal disk only |

The app enforces this itself: AU plugins are never moved, and any AU symlink is turned back into a real folder on launch.

## Requirements

- macOS 11 (Big Sur) or later
- Universal binary: Apple Silicon and Intel
- Xcode Command Line Tools (`xcode-select --install`)

## Build

```bash
chmod +x build.sh
./build.sh
```

The app appears in `build/Plugin Vault.app`. No installation required.

Or download the ready build from [Releases](../../releases).

## License

**PolyForm Noncommercial 1.0.0** — see [LICENSE](LICENSE). Free for personal and noncommercial use; commercial use and resale are prohibited.
