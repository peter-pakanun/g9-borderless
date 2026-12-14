#Requires AutoHotkey v2.0
#SingleInstance Force

; Use physical pixels regardless of Windows DPI scaling (e.g. 150%)
DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")

; --- Configuration (Physical Pixels on 5120x1440) ---
; Exact 21.5:9 (3440x1440) centered for Path of Exile 2 (no letterbox/pillarbox).
; Scales cleanly 4:3 (0.75x) down to 2580x1080 for streaming/encoding.
TARGET_X := 840
TARGET_Y := 0
TARGET_W := 3440
TARGET_H := 1440

; AHK-managed PowerToys FancyZones profile (single source of truth)
MANAGED_PROFILE_NAME := "PoE2 21.5:9 (AHK Managed)"
MANAGED_PROFILE_UUID := "{706F6532-2159-4148-8B00-000000003440}"

; --- Tray Menu ---
A_IconTip := "PoE2 21.5:9 Borderless & FancyZones Helper"
A_TrayMenu.Insert("1&", "Check FancyZones Status (Ctrl+Alt+Shift+F)", (*) => ShowFancyZonesGui("Check"))
A_TrayMenu.Insert("2&", "Sync '" MANAGED_PROFILE_NAME "' Profile", (*) => ShowFancyZonesGui("Sync"))
A_TrayMenu.Insert("3&") ; separator

; --- Hotkeys ---
; Ctrl + Alt + B       -> Toggle borderless 3440x1440 on active window
;                         (Avoids Win+Alt+B which is Windows 11's built-in HDR toggle)
; Ctrl + Alt + Shift+F -> Open FancyZones Check & Sync window
^!b::ToggleBorderless()
^+!f::ShowFancyZonesGui("Check")

; Stores original window state per HWND so pressing Ctrl+Alt+B again restores it
global SavedWindows := Map()
global StatusGui := ""
global StatusEdit := ""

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

RunFancyZonesManager(action) {
    global TARGET_X, TARGET_Y, TARGET_W, TARGET_H, MANAGED_PROFILE_NAME, MANAGED_PROFILE_UUID

    psScript := A_ScriptDir "\fancyzones_manager.ps1"
    if !FileExist(psScript)
        return "ERROR: Missing helper script:`r`n" psScript

    tmpFile := A_Temp "\poe2_fz_status_" A_TickCount ".txt"
    cmd := 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' psScript '"'
        . ' -Action ' action
        . ' -TargetX ' TARGET_X
        . ' -TargetY ' TARGET_Y
        . ' -TargetW ' TARGET_W
        . ' -TargetH ' TARGET_H
        . ' -ProfileName "' MANAGED_PROFILE_NAME '"'
        . ' -ProfileUuid "' MANAGED_PROFILE_UUID '"'
        . ' -OutFile "' tmpFile '"'

    exitCode := RunWait(cmd, A_ScriptDir, "Hide")
    if FileExist(tmpFile) {
        output := FileRead(tmpFile, "UTF-8")
        try FileDelete(tmpFile)
        return output
    }
    return "ERROR: fancyzones_manager.ps1 failed (exit code " exitCode ")."
}

ShowFancyZonesGui(initialAction := "Check") {
    global StatusGui, StatusEdit

    if IsObject(StatusGui) {
        try StatusGui.Destroy()
    }

    StatusGui := Gui("+AlwaysOnTop -MinimizeBox", "PoE2 21.5:9 - FancyZones Check & Sync")
    StatusGui.SetFont("s10", "Consolas")
    StatusEdit := StatusGui.AddEdit("w680 r20 ReadOnly -Wrap +HScroll", "Checking FancyZones...")

    StatusGui.SetFont("s9", "Segoe UI")
    btnSync := StatusGui.AddButton("w220 h30", "Sync AHK-Managed Profile")
    btnRefresh := StatusGui.AddButton("x+10 yp w120 h30", "Refresh Check")
    btnClose := StatusGui.AddButton("x+10 yp w100 h30", "Close")

    btnSync.OnEvent("Click", (*) => UpdateStatusText("Sync"))
    btnRefresh.OnEvent("Click", (*) => UpdateStatusText("Check"))
    btnClose.OnEvent("Click", (*) => StatusGui.Destroy())
    StatusGui.OnEvent("Escape", (*) => StatusGui.Destroy())

    StatusGui.Show("AutoSize Center")
    UpdateStatusText(initialAction)
}

UpdateStatusText(action) {
    global StatusEdit
    StatusEdit.Value := (action = "Sync" ? "Syncing AHK-managed FancyZones profile..." : "Checking active FancyZones layout...")
    StatusEdit.Value := RunFancyZonesManager(action)
}

ShowNotice(msg) {
    ToolTip(msg)
    SetTimer(() => ToolTip(), -1500)
}
