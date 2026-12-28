<img src="assets/icon.svg" width="64" height="64" alt="">

# Screenshotter

A fast, native macOS app for screenshots, annotations, GIFs and screen recordings.

**[⬇️ Download the latest release](https://github.com/RobnTheBin/screenshotter/releases/latest)** · macOS 14+ · Apple Silicon & Intel

## Features

- **Full-screen & area capture** — `⌃⇧3` / `⌃⇧4`, with window and UI element picking (`Space`)
- **Built-in annotation** — arrows, shapes, text, highlighter, blur, numbered steps
- **GIF & MP4 recording** — press `G` or `V` inside the area tool, or `⌃⇧5` to record the whole screen right away
- **Recording with commentary** — `⌃⇧6` records the whole screen with your microphone and the sound playing on your Mac
- **Floating previews** — copy, reveal, pin or drag captures straight from the corner of your screen
- **Automatic updates** — new releases are offered in the app, or use *Check for Updates…* in the menu
- **Tidy storage** — captures saved into monthly folders (default `~/Pictures/Screenshotter`)

## Install

1. Download the `.dmg` from [Releases](https://github.com/RobnTheBin/screenshotter/releases/latest) and drag **Screenshotter** into Applications.
2. The app isn't notarized yet, so the first launch is blocked. Go to **System Settings → Privacy & Security** and click **Open Anyway**
   (or run `xattr -dr com.apple.quarantine /Applications/Screenshotter.app`).
3. Grant **Screen Recording** permission when asked (and **Microphone**, the first time you record with commentary).

<details>
<summary><b>Keyboard shortcuts</b></summary>

| Key | Action |
| --- | --- |
| `⌃⇧3` | Capture full screen |
| `⌃⇧4` | Capture area |
| `⌃⇧5` | Record full screen, or the area drawn in the area tool (press again to finish) |
| `⌃⇧6` | Record full screen with commentary: microphone + system sound (press again to finish) |
| `Space` | Pick a window / UI element (hold `⌥` for whole window) |
| `A` `F` `R` `C` `L` | Arrow, freehand, rectangle, circle, line |
| `T` `H` `B` `N` | Text, highlighter, blur, numbered step |
| `S` | Adjust / move area (arrow keys nudge) |
| `G` / `V` | Record GIF / MP4 (press again to pause) |
| `⌘Z` / `⇧⌘Z` | Undo / redo |
| `Enter` or right-click | Confirm |

</details>

## Build from source

```bash
./scripts/build_app.sh release
open build/Screenshotter.app
```

Run tests with `swift test` (with only Command Line Tools installed, add `-Xswiftc -load-resolved-plugin -Xswiftc '/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib##TestingMacros'`).

To publish a release, push a tag like `v1.0.0` — GitHub Actions builds the universal DMG, attaches it to the release and publishes the update feed (`appcast.xml`) that installed copies check. Commit subjects since the previous tag become the release notes shown in the app.

Releases need three repository secrets: `SPARKLE_PRIVATE_KEY` (signs updates), `SIGNING_CERT_P12` (base64) and `SIGNING_CERT_PASSWORD` (code signing certificate). Keep backups: installed copies only accept updates signed with the same `SPARKLE_PRIVATE_KEY`.
