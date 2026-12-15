# PoE 2 32:9 Borderless & FancyZones Helper

Tooling for streaming **Path of Exile 2** on a 32:9 super-ultrawide monitor (such as the Samsung Odyssey G9 `5120×1440`) without paying 32:9 GPU/capture overhead or dealing with windowed title bars and misaligned FancyZones.

## Why This Exists (PoE 2 + 21.5:9 Aspect Ratio)

- **Exact PoE 2 aspect ratio = `21.5:9` (`3440×1440` at 1440p):** Path of Exile 2 caps its rendered aspect ratio at **`21.5:9`**. Anything wider produces left/right black bars (pillarboxing).
- **Clean stream downscaling:** `3440×1440` scales down by an exact **`3/4` (`0.75×`)** ratio to **`2580×1080`** for your streaming/encoding machine with zero aspect distortion or cropping.
- **Why not just run PoE 2 in 32:9 Borderless Fullscreen with black bars?** Even when PoE 2 adds black bars on a `5120×1440` monitor, borderless fullscreen still allocates a **`5120×1440` swapchain** (~7.37M pixels vs. ~4.95M at `3440×1440` — **~49% more pixels**). Full-screen post-processing/screen-space passes, upscalers, overlays, and OBS texture capture/scaling still pay that extra width overhead.
- **The solution:** Run PoE 2 in **Windowed** mode, strip its title bar/borders externally via Win32 (`SetWindowLongPtr` + `SetWindowPos`, zero DLL injection), and snap it to exact physical coordinates **`840, 0, 3440, 1440`** — while syncing PowerToys FancyZones to a matching **`840 | 3440 | 840`** profile so side apps (chat, IDE, browser) sit flush with zero gaps.

## Requirements

- Windows 10 / 11
- [AutoHotkey v2](https://www.autohotkey.com/)
- [Microsoft PowerToys (FancyZones)](https://learn.microsoft.com/en-us/windows/powertoys/fancyzones) *(optional, for FancyZones check & sync)*

## Usage

1. Double-click `borderless_toggle.ahk` (runs in the system tray).
2. In Path of Exile 2, set Display Mode to **Windowed**.
3. Use the hotkeys (or right-click the tray icon):

| Hotkey | Action |
| --- | --- |
| **`F13`** | Toggle borderless `3440×1440` Main Stage on the active window (automatically enters Main Stage mode). Press again to restore borders and previous position. |
| **`F14`** | Toggle **Global / Main Stage** mode for `Alt+Tab` (flashes a **Global** / **Main Stage** badge). |
| **`Alt + Tab`** *(in Main Stage)* | Native-style live DWM window-preview switcher cycling **only** through windows inside the `3440×1440` Main Stage (skips sidebars and OBS projectors on other monitors). Clicking outside or pressing `F14` restores native global `Alt+Tab`. |
| **`Ctrl + Alt + Shift + F`** | Open the **FancyZones Check & Sync** window to verify your active FancyZones layout and see exact pixel deltas/adjustments. |

> **Why not `Win + Alt + B`?** `Win + Alt + B` is Windows 11's built-in shortcut to toggle HDR on/off.

## FancyZones Verification & AHK-Managed Profile Sync

To eliminate manual FancyZones math and drift between your AHK window size and your side-panel zones:

- Press **`Ctrl + Alt + Shift + F`** (or use the tray menu) to inspect your active FancyZones layout against your physical monitor resolution (`5120×1440`) and PoE 2 target (`3440×1440`).
- It reports:
  - Active monitor physical resolution and Windows DPI scaling (DPI-aware).
  - Current FancyZones `columns-percentage` and computed pixel widths vs. target **`840 | 3440 | 840 px`** (`1641 | 6718 | 1641`, `show-spacing: false`).
  - Exact pixel delta (e.g., how many pixels of black bar per side a wider zone causes).
- Click **`Sync AHK-Managed Profile`** to automatically create/update the **`PoE2 21.5:9 (AHK Managed)`** custom layout in PowerToys FancyZones (`custom-layouts.json`, preserving all your existing layouts) and apply it to your active monitor (`applied-layouts.json`). First-time `.bak` backups are saved automatically.

You can also run the checker/sync directly from PowerShell:

```powershell
# Read-only check
.\fancyzones_manager.ps1 -Action Check

# Create/update & apply the AHK-managed FancyZones profile
.\fancyzones_manager.ps1 -Action Sync
```

## Configuration & Settings UI

Right-click the tray icon → **`Settings...`** (or double-click the tray icon) to configure everything without editing code (saved to `%AppData%\PoE2Borderless\settings.ini` for both Script and Packed EXE modes):

- **Main Stage Alt+Tab:** Enable/disable stage-scoped `Alt+Tab`.
- **Start with Windows:** Toggle auto-start (with Script vs. Packed EXE conflict detection and one-click overwrite).
- **Auto-Stage on Launch:** Table with per-app **Borderless** checkboxes—checked apps (e.g., `PathOfExileSteam.exe`) strip their title bar and snap to `3440×1440`; unchecked apps (e.g., custom-chrome browsers like `zen.exe`) keep their native chrome and snap flush via `DWMWA_EXTENDED_FRAME_BOUNDS` compensation. Pressing `F13` still restores normal position/style without fighting you until restart.
- **Alt+Tab Preview Size:** **`Normal`** (Windows 11 native thumbnail scale, `480×220` live DWM previews) or **`Compact`** (`304×140`).
- **Taskbar Center Mode:** **`Monitor Center`** (keeps PoE 2 dead-center on the curved G9) or **`Working Area`** (equalizes left/right sidebars).
- **Configurable Hotkeys:** Customize **Borderless Stage** (`F13`), **Global / Stage** (`F14`), and **FancyZones Check** (`Ctrl+Alt+Shift+F`) with any combination of `Ctrl / Alt / Shift / Win` + key.

### Left / Right Vertical Taskbar Support
Instead of relying on Windows' flaky auto-hide taskbar, you can dock a vertical taskbar on the **Left** or **Right** edge (e.g., via Windhawk's *Vertical Taskbar for Windows 11*, ExplorerPatcher, or StartAllBack):
- **OBS:** Needs **zero changes** — Game Capture and Window Capture capture PoE 2 / Browser at `3440×1440` regardless of X position.
- **Window Helper (`borderless_toggle.ahk`):** Automatically reads your DPI-aware `WorkingArea` and positions PoE 2 according to `CENTER_MODE` (`"monitor"` keeps it dead-center on the curved G9 at `X=840`; `"workarea"` equalizes left/right side panels).
- **FancyZones (`fancyzones_manager.ps1`):** Automatically detects the Left/Right taskbar width from `WorkingArea` and recalculates the 3-column FancyZones grid percentages when you press **`Ctrl + Alt + Shift + F` → `Sync AHK-Managed Profile`**.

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

The resulting `dist\borderless_toggle.exe` has no external file dependencies and can be moved anywhere on its own.

## Streaming & Setup Tips

For the full dual-PC OBS + capture-card optimization guide (`3440×1440` → `2560×1440 YUY2` → `2560×1080` 1:1 crop, active-only capture rules, and Lanczos vs. Area scaling), see [STREAMING_OPTIMIZATION.md](STREAMING_OPTIMIZATION.md).

- **Tray Icon & Menu:** Uses the bundled `app.ico` in both Script (`.ahk`) and Packed EXE (`;@Ahk2Exe-SetMainIcon app.ico`) modes, with all default AutoHotkey tray menu items removed (double-clicking the tray icon opens **Settings...**). All notifications use the rounded dark flash banner instead of Windows tooltips, and the Alt+Tab switcher & Main Stage flash banners automatically sync to your **Windows Accent Color** (watching live changes via `WM_DWMCOLORIZATIONCOLORCHANGED`).
- **Elevated games:** If a game runs as Administrator, run the script as Administrator or via `AutoHotkey64_UIA.exe`.
