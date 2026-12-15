# G9 Main Stage — 32:9 Ultrawide Borderless, FancyZones Sync & Scoped Alt+Tab

> Turn the center of an **ultrawide monitor** — **32:9 Odyssey G9 (`5120×1440` / `7680×2160`)** or **34" 21.5:9 (`3440×1440`)** — into a true borderless **Main Stage** (`21.5:9` or `16:9`), eliminating black-bar VRAM/DWM lag, auto-syncing PowerToys FancyZones (including Left/Right vertical taskbars), and scoping `Alt+Tab` to Main Stage windows with native live DWM previews.

Built originally for streaming **Path of Exile 2** on a 49" Samsung Odyssey G9 (`5120×1440`), and supports **34" `3440×1440` ultrawides** (`2560×1440` 16:9 center stage with `440 px` sidebars), 21:9 1080p ultrawides (`1920×1080` center), and 57" G9 (`7680×2160`).

![32:9 Odyssey G9 3-column Main Stage layout with right vertical taskbar](docs/images/g9-layout.jpg)

![Main Stage-scoped live DWM Alt+Tab preview switcher over Path of Exile 2](docs/images/alt-tab-switcher.jpg)

---

## Why This Exists (32:9 Letterboxing, VRAM & DWM Lag)

- **Exact PoE 2 aspect ratio = `21.5:9` (`3440×1440` at 1440p):** Path of Exile 2 caps its rendered aspect ratio at **`21.5:9`**. Anything wider produces left/right black bars (pillarboxing), and `3440×1440` scales down by an exact **`3/4` (`0.75×`)** ratio to **`2580×1080`** for streaming/encoding.
- **Why 32:9 Borderless Fullscreen with black bars still hurts performance:** Even when a game draws black pillarboxes on a `5120×1440` monitor, borderless fullscreen still allocates a **`5120×1440` swapchain** (~7.37M pixels vs. ~4.95M at `3440×1440` — **~49% more pixels**). Screen-space/post-processing shaders, overlays, `dwm.exe` HDR compositing, and OBS capture textures still pay that full 32:9 pixel & VRAM cost—which on 8 GB GPUs can push VRAM over the WDDM paging cliff and make browsers lag heavily.
- **Why not Samsung G9 hardware PBP?** Hardware Picture-by-Picture splits the monitor at the cable level but typically caps refresh rate (e.g., 120 Hz) and disables VRR/G-Sync and HDR.
- **The solution:** Run your game in **Windowed** mode, strip its title bar/borders externally via Win32, snap it cleanly to **`3440×1440`** in the center of the curved G9, sync PowerToys FancyZones to match pixel-for-pixel (even with a vertical taskbar), and scope `Alt+Tab` strictly to Main Stage windows.

---

## Safety & Anti-Cheat Note

- **Zero DLL injection, zero hooking into game processes, zero memory reading.**
- Uses only standard external Windows APIs (`SetWindowLongPtr`, `SetWindowPos`, `SetWinEventHook`, `DwmRegisterThumbnail`, `DwmGetWindowAttribute`).
- **Prebuilt `.exe` vs. running from source:** Compiled AutoHotkey executables occasionally trigger Windows SmartScreen or AV false positives. If you prefer not to run a prebuilt binary, install [AutoHotkey v2](https://www.autohotkey.com/) and run `borderless_toggle.ahk` directly—or compile your own single-file `.exe` in one command below.

---

## Features

- **Main Stage Borderless Toggle (`Ctrl + Alt + B`):** Strips title bar & borders and snaps the active window to your configured Main Stage (`3440×1440` default, DPI-aware physical pixels). Press again to restore original borders and position.
- **Auto-Stage on Launch (Per-App Table + Running App Picker):** Automatically stages listed apps on launch with a per-app **Borderless** checkbox and a dropdown of currently running apps:
  - **Checked** (e.g., `PathOfExileSteam.exe`, `PathOfExile.exe`) → strips title bar & borders and snaps to `3440×1440`.
  - **Unchecked** (e.g., custom-chrome browsers like `zen.exe`, `chrome.exe`, `firefox.exe`) → keeps native custom window chrome intact and snaps flush using `DWMWA_EXTENDED_FRAME_BOUNDS` shadow-frame compensation.
- **Main Stage-Scoped `Alt+Tab` (Native Live DWM Previews):**
  - Inside the Main Stage, `Alt+Tab` cycles **only** through Main Stage windows—skipping left/right sidebars, chat, and OBS projectors on other monitors.
  - Uses Windows' native `DwmRegisterThumbnail` API for live, aspect-ratio-preserved window previews (`Normal` or `Compact` card sizes), clickable cards with 12 px mouse-drift deadzone, separated keyboard selection ring vs. mouse hover highlight, and live **Windows Accent Color** sync (`WM_DWMCOLORIZATIONCOLORCHANGED`).
  - Clicking any outside window—or pressing **`Ctrl + Alt + G`**—flashes a rounded **`Global`** badge and restores native Windows `Alt+Tab` immediately. Returning to a Main Stage window re-arms Main Stage mode automatically.
- **PowerToys FancyZones Checker & AHK-Managed Sync (`Ctrl + Alt + Shift + F`):**
  - Verifies your active FancyZones layout against your physical primary monitor resolution, DPI scaling, and docked taskbar (`WorkingArea`), showing exact pixel deltas.
  - One-click sync creates/updates **`G9 Main Stage (AHK Managed)`** in PowerToys (`custom-layouts.json` / `applied-layouts.json`, preserving all existing layouts with automatic `.bak` backups).
- **Left / Right Vertical Taskbar Support:** Dynamically reads `WorkingArea` so a docked Left or Right taskbar (e.g., via Windhawk, ExplorerPatcher, or StartAllBack) trims only its side zone while keeping your Main Stage dead-center on the curved G9 (or centered in `WorkingArea` for equal sidebars).
- **Clean Native Tray & Settings UI:** Custom multi-size `app.ico`, default AHK tray menu removed, unified rounded dark flash cards (zero tooltips), and native **Start with Windows** auto-start with automatic **Script (`.ahk`) vs. Packed EXE (`.exe`)** conflict detection.

---

## Requirements

- Windows 10 / 11
- [AutoHotkey v2](https://www.autohotkey.com/) *(not needed if running the compiled single-file `.exe`)*
- [Microsoft PowerToys (FancyZones)](https://learn.microsoft.com/en-us/windows/powertoys/fancyzones) *(optional, for FancyZones check & sync)*

---

## Quick Start

1. Download **`borderless_toggle.exe`** (plus `SHA256SUMS.txt`) from [**GitHub Releases**](https://github.com/peter-pakanun/g9-borderless/releases/latest) — *or* clone the repo and run `borderless_toggle.ahk` directly with AutoHotkey v2.
2. Set your game's Display Mode to **Windowed**.
3. Double-click the tray icon (or right-click → **`Settings...`**) to pick a Main Stage preset, add Auto-Stage apps, or customize hotkeys.

### Default Hotkeys

| Hotkey | Action |
| --- | --- |
| **`Ctrl + Alt + B`** | Toggle borderless Main Stage on the active window (press again to restore). |
| **`Ctrl + Alt + G`** | Toggle **Global / Main Stage** mode for `Alt+Tab` (flashes **`Global`** / **`Main Stage`**). |
| **`Alt + Tab`** *(in Main Stage)* | Live DWM window-preview switcher for Main Stage windows only. Clicking outside or pressing `Ctrl + Alt + G` restores native global `Alt+Tab`. |
| **`Ctrl + Alt + Shift + F`** | Open the **FancyZones Check & Sync** window. |

> **Tips & Important Windows Notes:**
> - **Stream Deck / QMK / macro pad users:** You can rebind the Borderless and Global hotkeys to **`F13` / `F14`** (or any key combo) inside **Settings...**.
> - **Why not `Win + Alt + B`?** Windows 11 reserves `Win + Alt + B` to toggle HDR on/off (Settings warns if you bind it).
> - **Taskbar height on Windows 11:** For full `1440p` vertical stage height, either enable taskbar **auto-hide** or dock a **Left/Right vertical taskbar** (e.g., via Windhawk's *Vertical Taskbar for Windows 11*, ExplorerPatcher, or StartAllBack).
> - **Elevated (Administrator) games:** Windows UIPI blocks unelevated tools from moving Administrator windows—if you see the *"Run as Admin to stage this window"* warning, run `borderless_toggle.exe` as Administrator (or run `.ahk` via `AutoHotkey64_UIA.exe`).

### Stage Resolution Presets (Settings UI)

Configurable without editing code (saved to `%AppData%\G9MainStage\settings.ini`):

- `3440 × 1440` — **PoE 2 exact `21.5:9`** on 49" 32:9 (`5120×1440` → `840 | 3440 | 840 px`, scales 3/4 to `2580×1080`)
- `3360 × 1440` — Standard `21:9` on 49" 32:9 (`5120×1440` → `880 | 3360 | 880 px`)
- `2560 × 1440` — **Standard `16:9`** on **34" 21.5:9** (`3440×1440` → `440 | 2560 | 440 px`) or 49" 32:9 (`5120×1440` → `1280 | 2560 | 1280 px`)
- `1920 × 1080` — Standard `16:9` on 21:9 1080p (`2560×1080` → `320 | 1920 | 320 px`)
- `5160 × 2160` — `21.5:9` on 57" 32:9 (`7680×2160`)
- `3840 × 2160` — `16:9` on 57" 32:9 (`7680×2160`)
- **Custom** — Any width × height

---

## Build (Single-File Packed EXE)

Compile `borderless_toggle.ahk` into a **single self-contained 64-bit executable** (bundles both `app.ico` and `fancyzones_manager.ps1` via `FileInstall`) using `Ahk2Exe`:

```powershell
New-Item -ItemType Directory -Force -Path dist | Out-Null
& "C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe" `
  /in "borderless_toggle.ahk" `
  /out "dist\borderless_toggle.exe" `
  /icon "app.ico" `
  /base "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
```

The resulting `dist\borderless_toggle.exe` (~1.3 MB) has no external file dependencies and can be moved anywhere on its own.

---

## Dual-PC Streaming Optimization Guide

For the full dual-PC OBS + capture-card pipeline (`3440×1440` → `2560×1440 YUY2` → `2560×1080` 1:1 crop, active-only capture rules, Lanczos vs. Area scaling, and VRAM/DWM cliff notes), see [STREAMING_OPTIMIZATION.md](STREAMING_OPTIMIZATION.md).

## License

[MIT](LICENSE)
