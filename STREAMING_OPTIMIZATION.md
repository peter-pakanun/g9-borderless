# PoE 2 Dual-PC Streaming Optimization Guide (32:9 G9 → 21:9 Stream)

This document captures the end-to-end display, OBS, and capture-card pipeline for streaming **Path of Exile 2** from a `5120×1440` (32:9) Gaming PC to a dedicated Encoder PC with minimum GPU/CPU overhead and zero double-scaling.

---

## Pipeline Overview

```text
Gaming PC (Odyssey G9: 5120×1440 @ HDR ON)
 ├─ Left FancyZone:   840×1440  (companion app / notes)
 ├─ Center Stage:    3440×1440  (PoE 2 borderless via AHK, exact 21.5:9)
 └─ Right FancyZone:  840×1440  (stream chat)
        │
        ▼  OBS (Gaming PC, zero encoding, preview disabled, in tray)
           Canvas: 2560×1440 @ 60 FPS → single downscale to 2560×1072 (Area/Lanczos)
           Output: Fullscreen Projector (Preview) → Capture Card extended display
        │
        ▼  HDMI Capture Card: 2560×1440 @ 60 Hz, YUY2 (4:2:2)
        │
Encoder PC OBS
 └─ Canvas/Stream: 2560×1080 (21:9)
    Capture Card source cropped Top: 184 / Bottom: 184 → 2560×1072 placed 1:1 unscaled
    (4 px top/bottom letterbox, single final 4:2:2 → 4:2:0 stream encode)
```

---

## 1. Gaming PC Display & PoE 2 Setup

- **Why `3440×1440` (`21.5:9`) windowed borderless instead of 32:9 fullscreen with black bars:**
  - PoE 2 caps its rendered aspect ratio at **`21.5:9`**.
  - Full 32:9 borderless fullscreen (`5120×1440`) still allocates a **~7.37M pixel** swapchain (vs. **~4.95M pixels** at `3440×1440` — **~49% more pixels**), paying extra GPU cost across screen-space/post-processing shaders, overlays, DWM composition, and capture textures—even where black bars appear.
  - Running PoE 2 in **Windowed** mode and stripping its title bar/borders externally with `borderless_toggle.ahk` (`Ctrl + Alt + B` default, configurable in Settings) keeps the swapchain strictly `3440×1440` without DLL injection.
- **Keep FancyZones synced:** Press `Ctrl + Alt + Shift + F` to verify/sync the **`G9 Main Stage (AHK Managed)`** profile (`840 | 3440 | 840 px`, or dynamically adjusted for a Left/Right vertical taskbar).
- **Avoid G9 hardware PBP (Picture-by-Picture):** Samsung PBP splits the panel at the hardware level but typically caps refresh rate (e.g., 120 Hz) and disables VRR/G-Sync and HDR.
- **HDR hotkey note:** Never bind tools to `Win + Alt + B`—Windows 11 reserves it to toggle HDR on/off.

---

## 2. Gaming PC OBS Configuration (Zero-Encode Projector)

### Video & General
- **Base (Canvas) Resolution:** `2560×1440` *(matches the capture card display 1:1 so the Fullscreen Projector does no extra scaling).*
- **FPS:** `60` *(matches capture card & stream).*
- **Main Preview:** Right-click the OBS preview canvas → uncheck **`Enable Preview`**, then minimize OBS to the system tray.
- **Projector:** Right-click preview → **`Fullscreen Projector (Preview)`** → select the `2560×1440` capture card display.
- **Auto-restore projector:** Enable **Settings → General → Projectors → `Save projectors on exit`**.

### Scenes & Active-Only Capture
In OBS's `win-capture` plugin (`game-capture.c` and `window-capture.c`), both **Game Capture** and **Window Capture** check `obs_source_showing()` every frame and stop capturing/rendering when hidden.

- **Scene 1 — `PoE2`:**
  - Source: **Game Capture** targeting Path of Exile 2.
  - Check **`Limit capture framerate`** (avoids over-copying frames when PoE 2 runs above 60 FPS).
  - If your G9 runs **HDR** while the stream is **SDR**, check **`Force SDR`** in Game Capture properties (or verify HDR→SDR tone mapping on the encoder).
  - Transform: Fit to **`2560×1072`** centered inside `2560×1440` (`184 px` black bar top and bottom).
  - **Scale Filtering** (right-click source → Scale Filtering): **`Area`** or **`Lanczos`**.
    - GPU cost is negligible (~0.05–0.15 ms per frame at 60 FPS, zero CPU).
    - **Lanczos:** Sharpest static UI/item text, but can slightly shimmer on noisy ARPG ground textures during movement.
    - **Area:** Slightly cleaner in motion and compresses more efficiently at stream bitrates.
- **Scene 2 — `Browser`:**
  - Source: **Window Capture** targeting your browser.
  - Transform: Fit to **`2560×1072`** centered inside `2560×1440`.
- **Scene Transition:** Use a **150–250 ms Fade** instead of an instant Cut—since Game Capture stops while hidden, a brief fade hides the 1–2 frame resume blink when switching back to PoE 2.
- **Auto-Switch Scenes:** Use **Tools → Automatic Scene Switcher** (works while OBS is minimized to tray):
  - `Path of Exile 2` → `PoE2`
  - Browser → `Browser`
  - *"When no window matches"* → **Don't switch** *(prevents clicking left/right side panels or chat from flickering the stream).*

### Rules to Keep Inactive Scenes Stopped (`obs_source_showing == false`)
- Keep **Studio Mode OFF** (Preview counts as showing and keeps the other scene capturing).
- Do not leave **Multiview** or extra **Scene/Source Projectors** open.
- Do not attach per-source **NDI / Teleport** output filters (only project/output the single Main Program canvas).

---

## 3. Why `1440p60 YUY2` Beats `4K60 NV12` and LAN NDI/Teleport

| Approach | Chroma / Scaling Quality | Gaming PC Cost & Latency | Verdict |
| --- | --- | --- | --- |
| **`2560×1440 @ 60Hz YUY2` (Capture Card)** | **4:2:2** over HDMI; single GPU downscale to `2560×1072`; **1:1 crop** on encoder; single 4:2:2 → 4:2:0 encode | Lowest CPU & deterministic hardware latency | **Best** |
| `3840×2160 @ 60Hz NV12` (Capture Card) | Already subsampled to **4:2:0** before encoder downscaling → smears fine colored PoE 2 loot/UI text on double 4:2:0 | Low, but worse chroma clarity | Worse |
| OBS Teleport / DistroAV (NDI over LAN) | Native `21.5:9` without fake monitor/crop | Higher Gaming PC CPU packing cost + network latency/jitter | Worse for latency/perf |

---

## 4. Encoder PC OBS Configuration

- **Base (Canvas) & Output Resolution:** **`2560×1080`** (21:9 — accepted by streaming platforms).
- **Video Capture Device (Capture Card):**
  - Resolution: **`2560×1440`**
  - FPS: **`60`**
  - Video Format: **`YUY2`**
- **Crop/Pad Filter:** `Top: 184`, `Bottom: 184`, `Left: 0`, `Right: 0` → outputs exact **`2560×1072`**.
- **Canvas Placement:** Center at **1:1 scale (no resizing)** inside `2560×1080`.
  - Leaves a negligible `4 px` letterbox top and bottom while keeping horizontal and vertical pixels **1:1 sharp** with zero double-scaling.
