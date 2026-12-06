<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="SnapMark icon">

# SnapMark

**Capture, mark up and share your screen — the Mac way.**

A native macOS screenshot & annotation tool inspired by Flameshot,<br>
rebuilt from scratch with AppKit, ScreenCaptureKit and Core Animation.

[![CI](https://github.com/Imposter/snapmark/actions/workflows/ci.yml/badge.svg)](https://github.com/Imposter/snapmark/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/Imposter/snapmark?include_prereleases&sort=semver&label=release)](https://github.com/Imposter/snapmark/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
![Universal](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-6E56CF)
![Binary size](https://img.shields.io/badge/binary-~600%20KB-34C759)

[Features](#-features) · [Install](#-install) · [Shortcuts](#%EF%B8%8F-shortcuts) · [Build](#-build-from-source) · [Releases](#-releasing)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-annotate-dark.png">
  <img src="docs/screenshot-annotate-light.png" alt="SnapMark editing a selection: arrow, text, counters, highlighter, pixelate and the glass toolbar" width="880">
</picture>

</div>

---

## ✨ Features

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-snap-dark.png">
  <img src="docs/screenshot-snap-light.png" alt="Window snapping with the pixel loupe and size badge" width="880">
</picture>

<sub>Hover to snap to a window, with a pixel loupe for exact edges.</sub>

</div>

<table>
<tr>
<td width="50%" valign="top">

### 🎯 Capture
- **Freeze-frame** capture of every display at native resolution
- **Window snapping** — hover to highlight, click to grab
- Pixel **loupe** with coordinates for precise edges
- Resize from any edge or handle, nudge with the arrow keys
- Full screen, area, or **3-second delayed** capture

</td>
<td width="50%" valign="top">

### 🖍️ Markup
- Pen, highlighter, line, **tapered arrow**
- Rectangle & ellipse — outlined or filled
- Text, **auto-numbered counters**, pixelate
- **Everything stays editable** — select, move, recolor, resize, delete
- Unlimited undo / redo, <kbd>⇧</kbd> to snap angles & squares

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 📤 Output
- Copy to clipboard · Save · Save As (PNG / JPEG)
- **Open With** any app — Preview, Pixelmator, Mail…
- **Print** via the standard macOS print dialog
- **Pin** as a floating, zoomable always-on-top window
- **Copy text** from the capture with on-device OCR
- Optional *copy file path after saving*

</td>
<td width="50%" valign="top">

### 🍎 Native
- Lives in the menu bar, ~600 KB binary, no Electron or Qt
- GPU-composited overlay; only changed pixels are redrawn
- **Liquid Glass** toolbar on macOS 26, vibrancy on older systems
- Follows light/dark mode and your accent color
- Global hotkey without Accessibility permission
- Nothing leaves your Mac — no accounts, no uploads

</td>
</tr>
</table>

## 📦 Install

**With Homebrew:**

```bash
brew install --cask imposter/tap/snapmark
```

**From a release:** download the latest `SnapMark-x.y.z.dmg` from [Releases](https://github.com/Imposter/snapmark/releases/latest) and drag **SnapMark** into **Applications**.

> [!NOTE]
> Releases aren't notarized yet, so the first launch shows *"Apple could not verify SnapMark"*. Click **Done**, then
> open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to SnapMark. You only
> need to do this once. Or, from a terminal: `xattr -dr com.apple.quarantine /Applications/SnapMark.app`

Every release file carries a signed [build-provenance attestation](https://docs.github.com/actions/security-for-github-actions/using-artifact-attestations),
so you can check it was built by this repository's workflow:

```bash
gh attestation verify SnapMark-1.0.0.dmg --repo Imposter/snapmark
```

On first launch, allow SnapMark under **System Settings → Privacy & Security → Screen & System Audio Recording**, then press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd>.

## ⌨️ Shortcuts

<details open>
<summary><b>Capturing</b></summary>

| Action | Shortcut |
|---|---|
| Capture area | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd> &nbsp;*(or <kbd>⌃</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd>, <kbd>F13</kbd> / Print Screen — set in the menu)* |
| Select an area | Drag · hold <kbd>⇧</kbd> for a square |
| Capture a window | Hover, then click |
| Whole display | Click the desktop, or <kbd>⌘</kbd><kbd>A</kbd> |
| Move / resize selection | Drag inside / drag edges · <kbd>←</kbd><kbd>→</kbd><kbd>↑</kbd><kbd>↓</kbd> · <kbd>⇧</kbd>+arrows |
| Cancel | <kbd>Esc</kbd> |

</details>

<details open>
<summary><b>Output</b></summary>

| Action | Shortcut |
|---|---|
| Copy | <kbd>⏎</kbd> · <kbd>⌘</kbd><kbd>C</kbd> · double-click the selection |
| Save to folder | <kbd>⌘</kbd><kbd>S</kbd> |
| Save As… | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd> · <kbd>⌥</kbd>-click Save |
| Open in default app | <kbd>⌘</kbd><kbd>O</kbd> · toolbar ↗ for any app |
| Print | <kbd>⌘</kbd><kbd>P</kbd> |
| Pin to screen | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>P</kbd> |
| Copy text (OCR) | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>C</kbd> |

</details>

<details open>
<summary><b>Tools</b></summary>

| Key | Tool | Tips |
|:---:|---|---|
| <kbd>V</kbd> | Select & Move | Click to select · drag to move · <kbd>⌫</kbd> deletes · double-click text to edit |
| <kbd>P</kbd> | Pen | Smoothed freehand strokes |
| <kbd>M</kbd> | Highlighter | Translucent marker |
| <kbd>L</kbd> | Line | <kbd>⇧</kbd> snaps to 45° |
| <kbd>A</kbd> | Arrow | Tapered · <kbd>⇧</kbd> snaps to 45° |
| <kbd>R</kbd> | Rectangle | <kbd>F</kbd> toggles fill · <kbd>⇧</kbd> for a square |
| <kbd>O</kbd> | Ellipse | <kbd>F</kbd> toggles fill · <kbd>⇧</kbd> for a circle |
| <kbd>T</kbd> | Text | <kbd>⏎</kbd> commits · <kbd>⇧</kbd><kbd>⏎</kbd> new line |
| <kbd>N</kbd> | Counter | Numbers itself 1, 2, 3… |
| <kbd>B</kbd> | Pixelate | Redact passwords, emails, faces |

**Stroke width:** scroll wheel, <kbd>[</kbd> / <kbd>]</kbd>, or the size dots. **Undo / redo:** <kbd>⌘</kbd><kbd>Z</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Z</kbd>.

</details>

<details>
<summary><b>Pinned screenshots</b></summary>

| Action | How |
|---|---|
| Move | Drag |
| Zoom | Scroll · <kbd>⌘</kbd><kbd>0</kbd> for actual size |
| Opacity | <kbd>⌥</kbd> + scroll |
| Copy / Save / Open / Print | <kbd>⌘</kbd><kbd>C</kbd> · <kbd>⌘</kbd><kbd>S</kbd> · <kbd>⌘</kbd><kbd>O</kbd> · <kbd>⌘</kbd><kbd>P</kbd> · or right-click |
| Close | Double-click · <kbd>Esc</kbd> · <kbd>⌘</kbd><kbd>W</kbd> |

</details>

## 🤖 Automation

SnapMark registers a `snapmark://` URL scheme, so you can trigger it from scripts, Shortcuts, Raycast or Alfred:

```bash
open snapmark://capture   # select an area
open snapmark://full      # whole display
open snapmark://delay     # area, after 3 seconds
```

## 🛠 Build from source

Requires macOS 14+ and Swift 5.9+ (Xcode or the Command Line Tools).

```bash
./build.sh --install --run
```

The first build creates a self-signed **SnapMark Development** code-signing certificate and signs every local build
with it. macOS ties the Screen Recording permission to that certificate, so you grant it **once** and it survives
every rebuild after that.

<details>
<summary>About the development certificate</summary>

- Lives in its own keychain, `~/Library/Keychains/snapmark-dev.keychain-db` (password in `~/.config/snapmark/`), so your
  login keychain is untouched and builds never prompt.
- It's only for local builds. CI signs ad-hoc, and releases use your Developer ID if configured.
- `scripts/setup-dev-cert.sh --force` recreates it (you'll need to grant Screen Recording again);
  `--remove` deletes it.
- On creation, the script clears stale Screen Recording entries from older ad-hoc builds of SnapMark (this app only).

</details>

<details>
<summary>Build options</summary>

| Variable | Purpose |
|---|---|
| `SNAPMARK_VERSION` | Marketing version stamped into `Info.plist` (e.g. `1.2.0`) |
| `SNAPMARK_BUILD` | Build number |
| `SNAPMARK_UNIVERSAL=1` | Build arm64 + x86_64 (needs full Xcode) |
| `SNAPMARK_SIGN_IDENTITY` | Code-signing identity (e.g. Developer ID). `-` forces ad-hoc. Defaults to the development certificate locally, ad-hoc on CI |

`scripts/package.sh <version>` turns `build/SnapMark.app` into a `.dmg`, a `.zip` and `SHA256SUMS.txt` in `dist/`.

</details>

<details>
<summary>Project layout</summary>

```
Sources/SnapMark/
├── AppDelegate.swift     menu bar item, hotkey, preferences, URL scheme
├── CaptureSession.swift  one overlay per display, focus routing, output dispatch
├── ScreenCapturer.swift  ScreenCaptureKit capture + window list for snapping
├── EditorView.swift      selection, tools, input, loupe, export rendering
├── Annotation.swift      annotation model + shared renderer (on screen == exported)
├── Toolbar.swift         Liquid Glass / vibrancy toolbar and controls
├── Output.swift          clipboard, save, open with, print, OCR
├── PinWindow.swift       floating pinned screenshots
├── Toast.swift           confirmation HUD
├── HotKey.swift          Carbon global hotkeys
└── DemoRenderer.swift    debug-only renderer for the README screenshots
```

The README screenshots are rendered offscreen from the real editor views over a made-up desktop, so they
never contain anything from your screen. To regenerate them:

```bash
swift build && SNAPMARK_RENDER_DEMO=docs .build/debug/SnapMark
```

</details>

## 🚀 Releasing

Continuous integration runs on every push and pull request (`.github/workflows/ci.yml`): a universal build on the
newest and previous macOS SDKs, bundle and signature checks, a launch smoke test, and a downloadable `.dmg` artifact.

To publish a release, push a version tag:

```bash
git tag v1.0.0
git push origin v1.0.0
```

`.github/workflows/release.yml` builds a universal app, packages the `.dmg` and `.zip`, attests their build provenance,
and creates a GitHub Release with auto-generated notes. Tags with a suffix such as `v1.1.0-beta.1` are published as pre-releases.

Stable releases then update the Homebrew cask in
[`Imposter/homebrew-tap`](https://github.com/Imposter/homebrew-tap) (`.github/workflows/homebrew.yml`).
This needs a `HOMEBREW_TAP_TOKEN` secret: a fine-grained token with *Contents: Read and write* on the tap repository.
Run the **Homebrew tap** workflow from the Actions tab to publish an existing release by hand.

<details>
<summary>Optional: Developer ID signing & notarization</summary>

Gatekeeper only trusts apps signed with an Apple **Developer ID** certificate, which requires the
[Apple Developer Program](https://developer.apple.com/programs/). GitHub can't issue one. Once you have one, add
these repository secrets under **Settings → Secrets and variables → Actions**, and releases will be signed, notarized
and stapled automatically:

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE` | Base64 of your *Developer ID Application* `.p12` (`base64 -i cert.p12 \| pbcopy`) |
| `MACOS_CERTIFICATE_PASSWORD` | The `.p12` password |
| `MACOS_SIGNING_IDENTITY` | e.g. `Developer ID Application: Jane Doe (TEAMID)` |
| `NOTARY_APPLE_ID` | Your Apple ID email |
| `NOTARY_TEAM_ID` | Your 10-character team ID |
| `NOTARY_PASSWORD` | An app-specific password |

Without them, releases are ad-hoc signed and the notes include first-launch instructions.

</details>

## 📄 License

SnapMark is released under the [MIT License](LICENSE).

---

<div align="center">
<sub>Built with AppKit · ScreenCaptureKit · Core Animation · Vision</sub>
</div>
