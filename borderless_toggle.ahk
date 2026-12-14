#Requires AutoHotkey v2.0
#SingleInstance Force

; Use physical pixels regardless of Windows DPI scaling (e.g. 150%)
DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")

; --- Configuration (Physical Pixels on 5120x1440) ---
; Matches your "QAHD" FancyZones center column flush (818 | 3484 | 818):
TARGET_X := 818
TARGET_Y := 0
TARGET_W := 3484
TARGET_H := 1440

; Exact 21.5:9 (3440x1440) centered (uncomment these 4 lines if preferred):
; TARGET_X := 840
; TARGET_Y := 0
; TARGET_W := 3440
; TARGET_H := 1440

; Hotkey: Win + Alt + B  (# = Win, ! = Alt)
#!b::ToggleBorderless()

; Stores original window state per HWND so pressing the hotkey again restores it
global SavedWindows := Map()

ToggleBorderless() {
    global SavedWindows, TARGET_X, TARGET_Y, TARGET_W, TARGET_H

    ; Re-assert Per-Monitor V2 DPI awareness on this hotkey thread
    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")

    hwnd := WinExist("A")
    if !hwnd
        return

    ; Ignore desktop / taskbar windows
    cls := WinGetClass(hwnd)
    if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
        return

    GWL_STYLE   := -16
    GWL_EXSTYLE := -20
    ; WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU
    BORDER_MASK := 0x00CF0000
    ; WS_EX_DLGMODALFRAME | WS_EX_CLIENTEDGE | WS_EX_STATICEDGE
    EX_MASK     := 0x00020201
    ; SWP_NOZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW
    SWP_FLAGS   := 0x0064

    getLong := A_PtrSize = 8 ? "GetWindowLongPtr" : "GetWindowLong"
    setLong := A_PtrSize = 8 ? "SetWindowLongPtr" : "SetWindowLong"

    if SavedWindows.Has(hwnd) {
        state := SavedWindows.Delete(hwnd)
        DllCall(setLong, "ptr", hwnd, "int", GWL_STYLE, "ptr", state.style, "ptr")
        DllCall(setLong, "ptr", hwnd, "int", GWL_EXSTYLE, "ptr", state.exStyle, "ptr")
        DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
            , "int", state.x, "int", state.y, "int", state.w, "int", state.h
            , "uint", SWP_FLAGS)
        ShowNotice("Borderless OFF (restored)")
        return
    }

    ; Unmaximize first so SetWindowPos takes effect cleanly
    if (WinGetMinMax(hwnd) = 1)
        WinRestore(hwnd)

    ; Read current physical rect and styles
    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", hwnd, "ptr", rect)
    origX := NumGet(rect, 0, "int")
    origY := NumGet(rect, 4, "int")
    origW := NumGet(rect, 8, "int") - origX
    origH := NumGet(rect, 12, "int") - origY

    style   := DllCall(getLong, "ptr", hwnd, "int", GWL_STYLE, "ptr")
    exStyle := DllCall(getLong, "ptr", hwnd, "int", GWL_EXSTYLE, "ptr")

    SavedWindows[hwnd] := {
        style: style,
        exStyle: exStyle,
        x: origX,
        y: origY,
        w: origW,
        h: origH
    }

    ; Strip title bar, borders, and 3D edge chrome
    newStyle   := style & ~BORDER_MASK
    newExStyle := exStyle & ~EX_MASK
    DllCall(setLong, "ptr", hwnd, "int", GWL_STYLE, "ptr", newStyle, "ptr")
    DllCall(setLong, "ptr", hwnd, "int", GWL_EXSTYLE, "ptr", newExStyle, "ptr")

    ; Snap to target region in physical pixels
    DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
        , "int", TARGET_X, "int", TARGET_Y, "int", TARGET_W, "int", TARGET_H
        , "uint", SWP_FLAGS)

    ShowNotice("Borderless ON (" TARGET_W "x" TARGET_H " @ X=" TARGET_X ")")
}

ShowNotice(msg) {
    ToolTip(msg)
    SetTimer(() => ToolTip(), -1500)
}
