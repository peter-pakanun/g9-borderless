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
| **`Ctrl + Alt + B`** | Toggle borderless `3440×1440` centered (`X=840, Y=0`) on the active window. Press again to restore borders and previous position. |
| **`Ctrl + Alt + Shift + F`** | Open the **FancyZones Check & Sync** window to verify your active FancyZones layout and see exact pixel deltas/adjustments. |

> **Why `Ctrl + Alt + B` instead of `Win + Alt + B`?** `Win + Alt + B` is Windows 11's built-in shortcut to toggle HDR on/off.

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

## Configuration

The target region in `borderless_toggle.ahk` is the single source of truth for both borderless snapping and FancyZones syncing:

```ahk
TARGET_X := 840
TARGET_Y := 0
TARGET_W := 3440
TARGET_H := 1440
```

## Build (Packed EXE)

Compile `borderless_toggle.ahk` into a standalone 64-bit executable with the embedded `app.ico` using `Ahk2Exe` (included with AutoHotkey v2):

```powershell
New-Item -ItemType Directory -Force -Path dist | Out-Null
& "C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe" `
  /in "borderless_toggle.ahk" `
  /out "dist\borderless_toggle.exe" `
  /icon "app.ico" `
  /base "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
Copy-Item "fancyzones_manager.ps1" "dist\" -Force
```

> Keep `fancyzones_manager.ps1` next to `borderless_toggle.exe` so the FancyZones Check & Sync window works when running the packed executable.

## Streaming & Setup Tips

For the full dual-PC OBS + capture-card optimization guide (`3440×1440` → `2560×1440 YUY2` → `2560×1080` 1:1 crop, active-only capture rules, and Lanczos vs. Area scaling), see [STREAMING_OPTIMIZATION.md](STREAMING_OPTIMIZATION.md).

- **Tray Icon & Menu:** Uses the bundled `app.ico` in both Script (`.ahk`) and Packed EXE (`;@Ahk2Exe-SetMainIcon app.ico`) modes, with all default AutoHotkey tray menu items removed (double-clicking the tray icon opens the FancyZones Check & Sync window).
- **Auto-start (Tray Menu):** Right-click the tray icon and toggle **`Start with Windows`** (checkbox). It automatically detects whether you are running from a **Script (`.ahk`)** or a **Packed EXE (`.exe`)**; if the existing startup shortcut points to a different mode or path, it prompts to overwrite it (and adds an **`Overwrite Auto-Start to Current Mode`** tray item if deferred).
- **Elevated games:** If a game runs as Administrator, run the script as Administrator or via `AutoHotkey64_UIA.exe`.
