# Floats 2.2

A fast, minimal, native floating sticky-notes app for **macOS (Apple Silicon `arm64`)** and **Windows 10/11 (`x64`)**. 100% local — no accounts, no network access, no special permissions.

## Highlights in v2.2

- **Pure Frosted Glass & Zero-Lag UI (macOS):** Streamlined 3-tab Settings (`Appearance`, `Typography`, `Behavior`) with pure white frosted-glass glow, centered card headers, tickless sliders, pre-mounted GPU-composited panes, and instant note switching.
- **Glowing Focus Timer (macOS & Windows):** Start 5m, 15m, 25m, 45m (or custom on macOS) countdowns directly on any note with a hairline top progress bar, pulsing golden-coral completion glow, and audio chime.
- **Edge-Docking "Peek" Notes (macOS & Windows):** Drag any note to the left or right screen edge—or use the right-click menu—to tuck it into a 24 px tab that glides out on hover.
- **Smart Inline Formatting (macOS):** Automatic live styling for `# Headings`, `## Subheadings`, `` `code` ``, `- bullets`, and checked items directly in `NSTextStorage`.
- **Ultra-Compact Resizing & Contrast Guard (macOS & Windows):** Smooth free resizing down to `150 × 84` (`150 × 36` collapsed) with automatic light/dark text contrast protection.
- **Heavily Optimized Windows Native Build:** Compiled with `-O3 -flto -s` static C++17 (`mingw-w64`), double-buffered flicker-free `WM_PAINT` (`CreateCompatibleDC` + `BitBlt`), and zero external runtime dependencies.

## Download

- **macOS (Apple Silicon, macOS 13+):** Download **`Floats-2.2-macOS-arm64.zip`** from the [latest Release](../../releases/latest) (or [`dist/Floats-2.2-macOS-arm64.zip`](dist/Floats-2.2-macOS-arm64.zip)), unzip, and move `Floats.app` into `/Applications` or `~/Applications`.
- **Windows 10 / 11 (64-bit):** Download **`Floats-2.2-Windows-x64.zip`** from the [latest Release](../../releases/latest) (or [`dist/Floats-2.2-Windows-x64.zip`](dist/Floats-2.2-Windows-x64.zip)), unzip, and double-click `Floats.exe` (standalone, no installer or runtime required).
