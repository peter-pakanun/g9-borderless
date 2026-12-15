#Requires AutoHotkey v2.0
#SingleInstance Force
;@Ahk2Exe-SetMainIcon app.ico
;@Ahk2Exe-SetProductName PoE2 21.5:9 Borderless & FancyZones Helper

; Use physical pixels regardless of Windows DPI scaling (e.g. 150%)
DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")

; --- Configuration (Physical Pixels on 5120x1440) ---
; Exact 21.5:9 (3440x1440) for Path of Exile 2 (no letterbox/pillarbox).
; Scales cleanly 4:3 (0.75x) down to 2580x1080 for streaming/encoding.
; X position is computed dynamically so Left/Right docked taskbars work automatically.
TARGET_W := 3440
TARGET_H := 1440

; Centering mode when a Left/Right taskbar is docked:
;   "monitor"  = keep PoE 2 dead-center on the physical curved G9 (taskbar trims its side zone)
;   "workarea" = center PoE 2 inside WorkingArea (keeps left & right side zones equal width)
CENTER_MODE := "monitor"

; AHK-managed PowerToys FancyZones profile (single source of truth)
MANAGED_PROFILE_NAME := "PoE2 21.5:9 (AHK Managed)"
MANAGED_PROFILE_UUID := "{706F6532-2159-4148-8B00-000000003440}"

; Auto-start shortcut path (shell:startup)
STARTUP_LNK := A_Startup "\PoE2 Borderless Toggle.lnk"
AUTOSTART_MENU_LABEL := "Start with Windows"
CONFLICT_MENU_LABEL := "Overwrite Auto-Start to Current Mode"

; Stores original window state per HWND so pressing Ctrl+Alt+B again restores it
global SavedWindows := Map()
global StatusGui := ""
global StatusEdit := ""
global ConflictMenuShown := false

; --- Tray Icon & Custom-Only Tray Menu ---
ICON_PATH := A_ScriptDir "\app.ico"
if A_IsCompiled {
    TraySetIcon(A_ScriptFullPath, 1)
} else if FileExist(ICON_PATH) {
    TraySetIcon(ICON_PATH)
}

A_IconTip := "PoE2 21.5:9 Borderless & FancyZones Helper (" (A_IsCompiled ? "Packed EXE" : "Script") ")"

; Remove all default AutoHotkey tray menu items and build a clean custom menu
A_TrayMenu.Delete()
A_TrayMenu.Add("Check FancyZones Status (Ctrl+Alt+Shift+F)", (*) => ShowFancyZonesGui("Check"))
A_TrayMenu.Add("Sync '" MANAGED_PROFILE_NAME "' Profile", (*) => ShowFancyZonesGui("Sync"))
A_TrayMenu.Add() ; separator
A_TrayMenu.Add(AUTOSTART_MENU_LABEL, (*) => ToggleAutoStart())
A_TrayMenu.Add() ; separator
A_TrayMenu.Add("Reload", (*) => Reload())
A_TrayMenu.Add("Exit", (*) => ExitApp())
A_TrayMenu.Default := "Check FancyZones Status (Ctrl+Alt+Shift+F)"

; Sync tray checkmark and check for Script vs. Packed EXE startup conflicts on launch
InitAutoStart()

; --- Hotkeys ---
; Ctrl + Alt + B       -> Toggle borderless 3440x1440 on active window
;                         (Avoids Win+Alt+B which is Windows 11's built-in HDR toggle)
; Ctrl + Alt + Shift+F -> Open FancyZones Check & Sync window
^!b::ToggleBorderless()
^+!f::ShowFancyZonesGui("Check")

; ============================================================================
; Auto-Start Management (Script vs. Packed EXE conflict detection & resolution)
; ============================================================================

GetCurrentLaunchSpec() {
    if A_IsCompiled {
        return {
            mode: "Packed EXE",
            target: A_ScriptFullPath,
            args: "",
            dir: A_ScriptDir,
            entryPath: A_ScriptFullPath
        }
    }
    return {
        mode: "Script (.ahk)",
        target: A_AhkPath,
        args: '"' A_ScriptFullPath '"',
        dir: A_ScriptDir,
        entryPath: A_ScriptFullPath
    }
}

GetStartupShortcutInfo() {
    global STARTUP_LNK
    if !FileExist(STARTUP_LNK)
        return ""

    try {
        FileGetShortcut(STARTUP_LNK, &outTarget, &outDir, &outArgs)
    } catch {
        return { mode: "Unknown/Corrupt", target: "", args: "", entryPath: "(unreadable shortcut)" }
    }

    cleanArgs := Trim(outArgs, ' "')
    if RegExMatch(outTarget, "i)\.ahk$")
        return { mode: "Script (.ahk)", target: outTarget, args: outArgs, entryPath: outTarget }
    if RegExMatch(cleanArgs, "i)\.ahk$")
        return { mode: "Script (.ahk)", target: outTarget, args: outArgs, entryPath: cleanArgs }
    return { mode: "Packed EXE", target: outTarget, args: outArgs, entryPath: outTarget }
}

GetAutoStartState() {
    info := GetStartupShortcutInfo()
    if !IsObject(info)
        return { status: "disabled", existing: "" }

    cur := GetCurrentLaunchSpec()
    modeMatches := (info.mode = cur.mode)
    pathMatches := (StrLower(info.entryPath) = StrLower(cur.entryPath))
    targetMatches := (StrLower(info.target) = StrLower(cur.target))

    if (modeMatches && pathMatches && targetMatches)
        return { status: "synced", existing: info }

    return { status: "conflict", existing: info }
}

WriteAutoStartShortcut() {
    global STARTUP_LNK, ICON_PATH
    cur := GetCurrentLaunchSpec()
    iconFile := A_IsCompiled ? A_ScriptFullPath : (FileExist(ICON_PATH) ? ICON_PATH : "")
    FileCreateShortcut(
        cur.target,
        STARTUP_LNK,
        cur.dir,
        cur.args,
        "PoE2 21.5:9 Borderless & FancyZones Helper (" cur.mode ")",
        iconFile
    )
    RefreshAutoStartMenu()
    ShowNotice("Auto-start ON (" cur.mode ")")
}

RemoveAutoStartShortcut() {
    global STARTUP_LNK
    if FileExist(STARTUP_LNK)
        FileDelete(STARTUP_LNK)
    RefreshAutoStartMenu()
    ShowNotice("Auto-start OFF")
}

RefreshAutoStartMenu() {
    global AUTOSTART_MENU_LABEL, CONFLICT_MENU_LABEL, ConflictMenuShown

    state := GetAutoStartState()
    if (state.status = "disabled") {
        A_TrayMenu.Uncheck(AUTOSTART_MENU_LABEL)
    } else {
        A_TrayMenu.Check(AUTOSTART_MENU_LABEL)
    }

    if (state.status = "conflict") {
        if !ConflictMenuShown {
            A_TrayMenu.Insert("5&", CONFLICT_MENU_LABEL, (*) => OverwriteAutoStartPrompt(false))
            ConflictMenuShown := true
        }
    } else if ConflictMenuShown {
        try A_TrayMenu.Delete(CONFLICT_MENU_LABEL)
        ConflictMenuShown := false
    }
}

InitAutoStart() {
    RefreshAutoStartMenu()
    state := GetAutoStartState()
    if (state.status = "conflict") {
        ; Delay slightly so tray icon is ready before showing conflict prompt
        SetTimer(() => OverwriteAutoStartPrompt(true), -400)
    }
}

OverwriteAutoStartPrompt(isStartupCheck := false) {
    state := GetAutoStartState()
    if (state.status != "conflict") {
        RefreshAutoStartMenu()
        return
    }

    cur := GetCurrentLaunchSpec()
    ex := state.existing

    msg := "Auto-start conflict detected.`n`n"
        . "Current running mode: " cur.mode "`n"
        . "Current path: " cur.entryPath "`n`n"
        . "Registered auto-start mode: " ex.mode "`n"
        . "Registered path: " ex.entryPath "`n`n"
        . "Overwrite the Windows auto-start entry to use this " cur.mode "?"

    res := MsgBox(msg, "PoE2 Borderless - Auto-Start Conflict", "YesNo Icon!")
    if (res = "Yes") {
        WriteAutoStartShortcut()
    } else {
        RefreshAutoStartMenu()
    }
}

ToggleAutoStart() {
    state := GetAutoStartState()
    cur := GetCurrentLaunchSpec()

    if (state.status = "disabled") {
        WriteAutoStartShortcut()
        return
    }

    if (state.status = "synced") {
        RemoveAutoStartShortcut()
        return
    }

    ; Conflict state: offer Overwrite (Yes) / Disable (No) / Cancel
    ex := state.existing
    msg := "Auto-start is currently enabled for a different mode or path:`n`n"
        . "Registered: " ex.mode " (" ex.entryPath ")`n"
        . "Current:    " cur.mode " (" cur.entryPath ")`n`n"
        . "Yes = Overwrite auto-start to current " cur.mode "`n"
        . "No  = Disable auto-start`n"
        . "Cancel = Keep unchanged"

    res := MsgBox(msg, "PoE2 Borderless - Auto-Start Conflict", "YesNoCancel Icon?")
    if (res = "Yes") {
        WriteAutoStartShortcut()
    } else if (res = "No") {
        RemoveAutoStartShortcut()
    }
}

; ============================================================================
; Borderless Toggle (DPI-Aware Physical Pixels, Left/Right Taskbar Aware)
; ============================================================================

GetTargetRect() {
    global TARGET_W, TARGET_H, CENTER_MODE

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    prim := MonitorGetPrimary()
    MonitorGet(prim, &monL, &monT, &monR, &monB)
    MonitorGetWorkArea(prim, &workL, &workT, &workR, &workB)

    monW := monR - monL
    workW := workR - workL

    if (CENTER_MODE = "workarea") {
        x := workL + Round((workW - TARGET_W) / 2)
    } else {
        x := monL + Round((monW - TARGET_W) / 2)
    }

    ; Clamp horizontally inside WorkingArea so a wide Left/Right taskbar never overlaps PoE 2
    if (x < workL)
        x := workL
    if (x + TARGET_W > workR)
        x := workR - TARGET_W

    return { x: x, y: monT, w: TARGET_W, h: TARGET_H }
}

ToggleBorderless() {
    global SavedWindows

    ; Re-assert Per-Monitor V2 DPI awareness on this hotkey thread
    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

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
        , "int", target.x, "int", target.y, "int", target.w, "int", target.h
        , "uint", SWP_FLAGS)

    ShowNotice("Borderless ON (" target.w "x" target.h " @ X=" target.x ")")
}

; ============================================================================
; FancyZones Check & Sync GUI
; ============================================================================

RunFancyZonesManager(action) {
    global TARGET_W, TARGET_H, CENTER_MODE, MANAGED_PROFILE_NAME, MANAGED_PROFILE_UUID

    isTempPs := false
    if A_IsCompiled {
        psScript := A_Temp "\poe2_fz_manager_" A_TickCount ".ps1"
        FileInstall("fancyzones_manager.ps1", psScript, 1)
        isTempPs := true
    } else {
        psScript := A_ScriptDir "\fancyzones_manager.ps1"
        if !FileExist(psScript)
            return "ERROR: Missing helper script:`r`n" psScript
    }

    tmpFile := A_Temp "\poe2_fz_status_" A_TickCount ".txt"
    cmd := 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' psScript '"'
        . ' -Action ' action
        . ' -TargetW ' TARGET_W
        . ' -TargetH ' TARGET_H
        . ' -CenterMode ' CENTER_MODE
        . ' -ProfileName "' MANAGED_PROFILE_NAME '"'
        . ' -ProfileUuid "' MANAGED_PROFILE_UUID '"'
        . ' -OutFile "' tmpFile '"'

    exitCode := RunWait(cmd, A_ScriptDir, "Hide")
    if isTempPs
        try FileDelete(psScript)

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
