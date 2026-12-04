# Floats 2.0

A native, lightweight macOS floating sticky-notes app built with **Swift, SwiftUI, and AppKit** — tuned for **Apple Silicon (M4 MacBook Air / macOS 13+)** with Display P3 sRGB color accuracy and zero background bloat.

## What's New in 2.0

- **Searchable Notes Manager**: Manage all notes from a dedicated split-view window (`Menu Bar → Notes Manager`) with instant search, live preview, photo/pin/freeze badges, and per-note styling.
- **Per-Note Customization**: Independent **Paper Color**, **Text Color**, **Font**, **Font Size**, **Pin on Top**, and **Freeze Protection** per note.
- **Smart Photo Controls**: Drag-and-drop or import photos into notes, resize attachments (`Small 40%`, `Medium 60%`, `Large 76%`, `Fit Note 90%`), and strip accidental pasted image filenames with **Remove Image Name Text Only**.
- **Rich Exports & Backups**: Export individual notes as **PDF**, **PNG**, or **JPEG**, or export a full **JSON Backup** archive of all notes.
- **Built-In App Doctor (100% Local)**: Run safe local diagnostics from `Settings → App Doctor` to detect and fix missing image references, orphan image files, off-screen windows, or unreadable opacity — with zero network access and zero special macOS permissions required.
- **M4 & Apple Silicon Reliability Fixes**:
  - Fixed long-note scrolling when no photos are attached.
  - Fixed IME / cursor-jump issues while typing.
  - Added debounced disk saves (`0.35s`) + flush on close/quit to reduce SSD wear.
  - Bounded `NSCache` image memory (`40` images / `64 MB` cap).
  - Clamped note windows to active display `visibleFrame` bounds across multi-display setups.
  - Fixed Dark Mode preview contrast in Settings and sRGB hex conversion for Display P3 screens.
  - Fixed PDF multi-page pagination infinite-loop edge case and surfaced export error alerts.
  - Full backward compatibility with existing v1.x `notes.json` files.

## Download & Install

1. Download [`dist/Floats-macOS-arm64.zip`](dist/Floats-macOS-arm64.zip).
2. Unzip and move `Floats.app` into `/Applications` or `~/Applications`.
3. Open `Floats.app` (on first launch, right-click → **Open** if macOS prompts for an ad-hoc signed app).

## Build from Source

```bash
xcodebuild -project Floats.xcodeproj -scheme Floats -configuration Release CODE_SIGNING_ALLOWED=NO build
```

## Run Stress Tests

```bash
SDK="$(xcrun --show-sdk-path)"
swiftc -parse-as-library -target arm64-apple-macos13.0 -sdk "$SDK" \
  -O -framework AppKit -framework SwiftUI -framework PDFKit -framework UniformTypeIdentifiers -framework Combine \
  Floats/AppDelegate.swift Floats/FloatNotesModel.swift Floats/FloatNoteViews.swift \
  Floats/FloatsSettingsView.swift Floats/NotesManagerView.swift Tests/NoteStoreStressTests.swift \
  -o /tmp/Floats_tests_bin && /tmp/Floats_tests_bin
```
