<img src="assets/icon.svg" width="64" height="64" alt="">

# Screenshotter

A modern, macOS-native screen capture, annotation, and GIF/video recording utility inspired by ShareX's workflow and CleanShot's floating previews.

## Features

- **Full Screen Capture** (`⌃⇧3` by default) — Captures the display under your cursor at full Retina resolution via `ScreenCaptureKit`.
- **Monthly Organized Storage** — Saves all screenshots, GIFs, and videos into automatic monthly subfolders (`yyyy-MM`, `yyyy/MM`, or `yyyy-MM (MMMM)`) inside your chosen Preferences folder (default `~/Pictures/Screenshotter`).
- **Area Capture + Live Annotation Editor** (`⌃⇧4` by default):
  - Draw a selection rectangle, then resize via 8 handles, drag to reposition, or nudge pixel-by-pixel with arrow keys (`Shift + Arrow` for 10pt).
  - **Element Selection** — press `Space` before dragging to hover-highlight windows and UI elements. **Left-click** picks the element and opens the usual editor; **Right-click** (or Enter) captures it immediately. Hold `⌥` to snap to the whole window; dragging still draws a regular area; `Space` again returns to the crosshair. Detecting individual UI elements (not just windows) needs **Accessibility** permission, which is requested the first time you use it.
  - Built-in single-key annotation tools:
    - `A` — Arrow
    - `F` — Freehand drawing
    - `R` — Rectangle (hold `Shift` for square)
    - `C` — Circle / Ellipse (hold `Shift` for circle)
    - `T` — Inline Text
    - `L` — Straight Line (hold `Shift` for 45° snap)
    - `H` — Highlighter
    - `B` — Pixelate / Blur redaction
    - `N` — Numbered Step Badge (`1`, `2`, `3`…)
    - `S` — Adjust / move area
    - `⌘Z` / `⇧⌘Z` — Undo / Redo
  - Confirm with **Enter** or **Right-Click**.
- **Unified GIF & Video Recording inside the Area Tool**:
  - `G` — Start recording an animated **GIF** of the selected area; press `G` again to **pause / resume**.
  - `V` — Start recording an H.264 **MP4 Video** of the selected area; press `V` again to **pause / resume** (timestamps adjust seamlessly with no frozen gaps).
  - Finalize with **Enter** or **Right-Click** (or via the floating Recording HUD).
- **Stacked Floating Thumbnail Overlay**:
  - Multiple captures stack vertically in your chosen corner (default Bottom Right).
  - Customizable visibility toggle, corner placement, card size, stack limit, auto-hide duration, and hide conditions (timeout, manual only, or app switch).
  - **Drag right** on any thumbnail to dismiss it smoothly; hover to pause auto-hide.
  - Customizable **Left-Click** (default: Reveal in Finder), **Middle-Click** (default: Open File), and **Right-Click** (default: Copy to Clipboard) actions, plus quick-action buttons (Copy, Reveal, Pin, Move to Trash) and automatic clipboard copying.

## Build & Run

```bash
./scripts/build_app.sh release
open build/Screenshotter.app
```

> **Note:** On first capture, macOS will prompt for **Screen Recording** permission in *System Settings → Privacy & Security → Screen & System Audio Recording*.

## Run Tests

```bash
swift test -Xswiftc -load-resolved-plugin -Xswiftc '/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib##TestingMacros'
```
