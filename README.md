# Floats 2.1

A minimal, native macOS floating sticky-notes app built with **Swift, SwiftUI, and AppKit** for Apple Silicon (`arm64`, macOS 13+). 100% local — no accounts, no network access, no Accessibility permissions.

## Highlights

- **Pure Floating Paper**: Seamless rounded note windows with customizable corner radius (`Sharp` to `Rounded`), translucent macOS glass, adaptive Dark Mode contrast, and zero toolbar clutter.
- **Right-Click Everything**: Right-click anywhere inside a note for **Insert Image…**, **Paste Image**, **Insert Checklist Item**, **Style & Paper**, **Pin**, **Collapse**, **Freeze**, **Duplicate**, **Export (PDF / PNG / JPEG)**, and **Move to Trash**.
- **Drag-and-Drop Images & Checklists**: Drop photos from Finder, Photos, or browsers directly onto notes, click `☐` / `- [ ]` to toggle tasks, and click links inline.
- **Minimal Menu Bar & Live Counter**: Shows your open window count right in the menu bar, lets you select active or background windows, and controls any note in one click.
- **Frosted-Glass Notes Manager & Settings**: Search notes or `#tags`, filter by paper color, recover deleted notes from a 30-day Trash, toggle **Launch at Login**, use global shortcuts (`⌘⇧N` New Note · `⌘⇧F` Notes Manager), and run local-only **App Doctor** health checks with JSON Backup & Restore.

## Install

1. Download **`Floats-macOS-arm64.zip`** from the [latest Release](../../releases/latest) (or [`dist/Floats-macOS-arm64.zip`](dist/Floats-macOS-arm64.zip)).
2. Unzip and move `Floats.app` to `/Applications` or `~/Applications`.
3. Open `Floats.app` (on first launch, right-click → **Open** if macOS prompts for an ad-hoc signed app).

## Build from Source

```bash
xcodebuild -project Floats.xcodeproj -scheme Floats -configuration Release CODE_SIGNING_ALLOWED=NO build
```
