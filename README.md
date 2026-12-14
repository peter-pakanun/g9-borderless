# G9 Borderless Toggle

AutoHotkey v2 script to toggle borderless windowed mode on a custom centered region of a 32:9 ultrawide monitor (e.g., Samsung Odyssey G9 `5120×1440`), with Per-Monitor V2 DPI awareness so coordinates remain exact at any Windows scaling level.

## Requirements

- Windows 10 / 11
- [AutoHotkey v2](https://www.autohotkey.com/)

## Usage

1. Run `borderless_toggle.ahk` (double-click to keep it running in the system tray).
2. Set your game to **Windowed** mode and focus its window.
3. Press **`Ctrl + Alt + B`** to toggle:
   - **ON:** Removes title bar and window borders and snaps the window to the configured physical-pixel rectangle.
   - **OFF:** Restores the window's original borders, style, and position.

## Configuration

Edit the top of `borderless_toggle.ahk` to change the target rectangle (in physical pixels) or hotkey:

```ahk
; Exact 21.5:9 (3440x1440) centered on 5120x1440 (scales cleanly 4:3 to 2580x1080)
TARGET_X := 840
TARGET_Y := 0
TARGET_W := 3440
TARGET_H := 1440
```

## Notes

- To auto-start with Windows, place a shortcut to `borderless_toggle.ahk` in `shell:startup` (`Win + R` → `shell:startup`).
- For games running elevated (as Administrator), run the script as Administrator or via `AutoHotkey64_UIA.exe`.
