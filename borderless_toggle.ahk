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
STAGE_ALTTAB_MENU_LABEL := "Main Stage Alt+Tab"

; --- Runtime State ---
global SavedWindows := Map()
global StatusGui := ""
global StatusEdit := ""
global ConflictMenuShown := false

; Main Stage Alt+Tab state
global StageAltTabEnabled := true
global GlobalOverride := false
global LastFocusInStage := false
global StageCycleActive := false
global StageCycleList := []
global StageCycleIdx := 1
global SwitcherGui := ""
global SwitcherCards := []
global SwitcherThumbs := []
global FlashGui := ""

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
A_TrayMenu.Add(STAGE_ALTTAB_MENU_LABEL, (*) => ToggleStageAltTabFeature())
A_TrayMenu.Check(STAGE_ALTTAB_MENU_LABEL)
A_TrayMenu.Add(AUTOSTART_MENU_LABEL, (*) => ToggleAutoStart())
A_TrayMenu.Add() ; separator
A_TrayMenu.Add("Reload", (*) => Reload())
A_TrayMenu.Add("Exit", (*) => ExitApp())
A_TrayMenu.Default := "Check FancyZones Status (Ctrl+Alt+Shift+F)"

; Sync tray checkmark and check for Script vs. Packed EXE startup conflicts on launch
InitAutoStart()

; Hook foreground window changes to detect entering/leaving Main Stage
InitFocusHook()

; --- Hotkeys ---
; F13                  -> Toggle borderless 3440x1440 Main Stage on active window
; F14                  -> Toggle Global / Main Stage Alt+Tab mode
; Ctrl + Alt + Shift+F -> Open FancyZones Check & Sync window
F13::ToggleBorderless()
F14::ToggleGlobalStageHotkey()
^+!f::ShowFancyZonesGui("Check")

; Stage-scoped Alt+Tab (only intercepts when focused inside Main Stage & not in Global mode)
#HotIf ShouldInterceptAltTab()
!Tab::StageAltTab(1)
+!Tab::StageAltTab(-1)
#HotIf

#HotIf StageCycleActive
~*LAlt up::CommitStageAltTab()
~*RAlt up::CommitStageAltTab()
*Escape::CancelStageAltTab()
#HotIf

; ============================================================================
; Main Stage Alt+Tab & Focus Tracking
; ============================================================================

InitFocusHook() {
    global LastFocusInStage, WinEventProc, WinEventHook

    hwnd := WinExist("A")
    LastFocusInStage := hwnd ? IsMainStageWindow(hwnd) : false

    ; EVENT_SYSTEM_FOREGROUND = 0x0003, WINEVENT_SKIPOWNPROCESS = 0x0002
    WinEventProc := CallbackCreate(OnForegroundEvent, "Fast", 7)
    WinEventHook := DllCall("SetWinEventHook"
        , "uint", 0x0003, "uint", 0x0003
        , "ptr", 0
        , "ptr", WinEventProc
        , "uint", 0, "uint", 0
        , "uint", 0x0002
        , "ptr")
    OnExit(CleanupFocusHook)
}

CleanupFocusHook(*) {
    global WinEventHook, WinEventProc
    if IsSet(WinEventHook) && WinEventHook
        DllCall("UnhookWinEvent", "ptr", WinEventHook)
    if IsSet(WinEventProc) && WinEventProc
        CallbackFree(WinEventProc)
}

OnForegroundEvent(hWinEventHook, event, hwnd, idObject, idChild, dwEventThread, dwmsEventTime) {
    if !hwnd
        return
    SetTimer(() => HandleFocusChange(hwnd), -15)
}

HandleFocusChange(hwnd) {
    global StageAltTabEnabled, GlobalOverride, LastFocusInStage, StageCycleActive

    if StageCycleActive
        return

    if !DllCall("IsWindow", "ptr", hwnd)
        return

    ; Ignore transient shell/task-switcher windows so we don't flash falsely
    cls := ""
    try cls := WinGetClass(hwnd)
    if (cls = "" || cls = "MultitaskingViewFrame" || cls = "TaskListThumbnailWnd"
        || cls = "XamlExplorerHostIslandWindow" || cls = "NotifyIconOverflowWindow"
        || cls = "Windows.UI.Core.CoreWindow")
        return

    nowInStage := IsMainStageWindow(hwnd)

    if (nowInStage = LastFocusInStage)
        return

    LastFocusInStage := nowInStage

    if !StageAltTabEnabled
        return

    if !nowInStage {
        ; Left Main Stage by clicking an outside window -> native Global Alt+Tab active
        if !GlobalOverride
            ShowModeFlash("Global", Chr(0xE774), "60A5FA")
    } else {
        ; Returned to Main Stage -> automatically re-arm Main Stage Alt+Tab
        if GlobalOverride {
            GlobalOverride := false
        }
        ShowModeFlash("Main Stage", Chr(0xE7F4), "FFB830")
    }
}

ToggleStageAltTabFeature() {
    global StageAltTabEnabled, STAGE_ALTTAB_MENU_LABEL, GlobalOverride
    StageAltTabEnabled := !StageAltTabEnabled
    if StageAltTabEnabled {
        GlobalOverride := false
        A_TrayMenu.Check(STAGE_ALTTAB_MENU_LABEL)
        ShowModeFlash("Main Stage", Chr(0xE7F4), "FFB830")
    } else {
        CancelStageAltTab()
        A_TrayMenu.Uncheck(STAGE_ALTTAB_MENU_LABEL)
        ShowModeFlash("Global", Chr(0xE774), "60A5FA")
    }
}

ToggleGlobalStageHotkey() {
    global StageAltTabEnabled, GlobalOverride, LastFocusInStage

    if !StageAltTabEnabled {
        ShowModeFlash("Global", Chr(0xE774), "60A5FA")
        return
    }

    hwnd := WinExist("A")
    inStage := hwnd ? IsMainStageWindow(hwnd) : false
    LastFocusInStage := inStage

    if !inStage {
        ; Already outside Main Stage -> already in Global mode
        ShowModeFlash("Global", Chr(0xE774), "60A5FA")
        return
    }

    GlobalOverride := !GlobalOverride
    if GlobalOverride {
        CancelStageAltTab()
        ShowModeFlash("Global", Chr(0xE774), "60A5FA")
    } else {
        ShowModeFlash("Main Stage", Chr(0xE7F4), "FFB830")
    }
}

ShouldInterceptAltTab() {
    global StageAltTabEnabled, GlobalOverride, StageCycleActive
    if StageCycleActive
        return true
    if (!StageAltTabEnabled || GlobalOverride)
        return false
    hwnd := WinExist("A")
    return hwnd ? IsMainStageWindow(hwnd) : false
}

IsSwitchableAppWindow(hwnd) {
    if !hwnd || !DllCall("IsWindowVisible", "ptr", hwnd)
        return false

    ; Ignore minimized windows (they aren't visually occupying the Main Stage)
    try {
        if (WinGetMinMax(hwnd) = -1)
            return false
    } catch {
        return false
    }

    cls := ""
    title := ""
    try {
        cls := WinGetClass(hwnd)
        title := WinGetTitle(hwnd)
    } catch {
        return false
    }

    if (title = "" || cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd"
        || cls = "Shell_SecondaryTrayWnd" || cls = "AutoHotkeyGUI")
        return false

    ; Skip tool windows unless they explicitly have WS_EX_APPWINDOW
    getLong := A_PtrSize = 8 ? "GetWindowLongPtr" : "GetWindowLong"
    exStyle := DllCall(getLong, "ptr", hwnd, "int", -20, "ptr")
    if ((exStyle & 0x00000080) && !(exStyle & 0x00040000)) ; WS_EX_TOOLWINDOW & !WS_EX_APPWINDOW
        return false

    ; Skip DWM-cloaked UWP / other-virtual-desktop ghost windows
    cloaked := 0
    DllCall("dwmapi\DwmGetWindowAttribute", "ptr", hwnd, "uint", 14, "uint*", &cloaked, "uint", 4)
    if cloaked
        return false

    return true
}

IsMainStageWindow(hwnd) {
    if !IsSwitchableAppWindow(hwnd)
        return false

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

    rect := Buffer(16, 0)
    if !DllCall("GetWindowRect", "ptr", hwnd, "ptr", rect)
        return false

    wL := NumGet(rect, 0, "int")
    wT := NumGet(rect, 4, "int")
    wR := NumGet(rect, 8, "int")
    wB := NumGet(rect, 12, "int")
    wW := wR - wL
    wH := wB - wT
    if (wW <= 0 || wH <= 0)
        return false

    ; Compute overlap ratio with the Main Stage rectangle (>= 50% inside Main Stage)
    ovL := Max(wL, target.x)
    ovT := Max(wT, target.y)
    ovR := Min(wR, target.x + target.w)
    ovB := Min(wB, target.y + target.h)

    if (ovR <= ovL || ovB <= ovT)
        return false

    overlapArea := (ovR - ovL) * (ovB - ovT)
    winArea := wW * wH
    return (overlapArea / winArea) >= 0.5
}

GetMainStageWindows() {
    list := []
    for hwnd in WinGetList() {
        if IsMainStageWindow(hwnd)
            list.Push(hwnd)
    }
    return list
}

StageAltTab(dir := 1) {
    global StageCycleActive, StageCycleList, StageCycleIdx

    isFirstPress := !StageCycleActive
    if isFirstPress {
        StageCycleList := GetMainStageWindows()
        if (StageCycleList.Length <= 1) {
            ShowModeFlash("Main Stage (1 window)", Chr(0xE7F4), "FFB830")
            return
        }
        StageCycleActive := true
        StageCycleIdx := (dir > 0) ? 2 : StageCycleList.Length
    } else {
        StageCycleIdx += dir
        if (StageCycleIdx > StageCycleList.Length)
            StageCycleIdx := 1
        else if (StageCycleIdx < 1)
            StageCycleIdx := StageCycleList.Length
    }

    ; Fast-tap optimization: if Alt is already released, switch immediately with zero HUD delay
    if !GetKeyState("Alt", "P") {
        CommitStageAltTab()
        return
    }

    if isFirstPress
        ShowStageSwitcherHud()
    else
        UpdateStageSwitcherSelection()
}

CommitStageAltTab() {
    global StageCycleActive, StageCycleList, StageCycleIdx, LastFocusInStage

    if !StageCycleActive
        return

    targetHwnd := (StageCycleIdx >= 1 && StageCycleIdx <= StageCycleList.Length)
        ? StageCycleList[StageCycleIdx] : 0

    StageCycleActive := false
    HideStageSwitcherHud()

    if (targetHwnd && DllCall("IsWindow", "ptr", targetHwnd)) {
        LastFocusInStage := true
        try WinActivate(targetHwnd)
    }
}

CancelStageAltTab() {
    global StageCycleActive
    if !StageCycleActive
        return
    StageCycleActive := false
    HideStageSwitcherHud()
}

ApplyWin11RoundedCorners(hwnd) {
    ; DWMWA_WINDOW_CORNER_PREFERENCE (33) = DWMWCP_ROUND (2)
    pref := 2
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "uint", 33, "int*", &pref, "uint", 4)
    ; DWMWA_USE_IMMERSIVE_DARK_MODE (20) = 1
    dark := 1
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "uint", 20, "int*", &dark, "uint", 4)
}

ShowStageSwitcherHud() {
    global SwitcherGui, SwitcherCards, SwitcherThumbs, StageCycleList, StageCycleIdx

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()
    HideStageSwitcherHud()

    ; Card dimensions (logical px; DWM thumbnails use physical client coords via MapWindowPoints)
    maxCols := 4
    cardW := 320
    thumbW := 304
    thumbH := 140
    titleH := 26
    pad := 8
    cardH := titleH + thumbH + pad * 2
    gap := 14
    margin := 18
    headerH := 26

    count := StageCycleList.Length
    cols := Min(count, maxCols)
    rows := Ceil(count / maxCols)

    guiW := margin * 2 + cols * cardW + (cols - 1) * gap
    guiH := margin * 2 + headerH + 8 + rows * cardH + (rows - 1) * gap

    ; Non-activating, click-through native-style dark switcher
    SwitcherGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000020")
    SwitcherGui.BackColor := "181B24"
    ApplyWin11RoundedCorners(SwitcherGui.Hwnd)

    SwitcherGui.SetFont("s9 Bold cFFB830", "Segoe UI")
    SwitcherGui.AddText("x" margin " y" margin " w" (guiW - margin * 2) " h" headerH " +0x200", "MAIN STAGE  (Alt+Tab  •  F14 Global)")

    SwitcherCards := []
    SwitcherThumbs := []

    for i, hwnd in StageCycleList {
        col := Mod(i - 1, maxCols)
        row := (i - 1) // maxCols
        cx := margin + col * (cardW + gap)
        cy := margin + headerH + 8 + row * (cardH + gap)

        title := ""
        try title := WinGetTitle(hwnd)
        if (StrLen(title) > 36)
            title := SubStr(title, 1, 33) "..."

        isSel := (i = StageCycleIdx)
        borderBg := isSel ? "FFB830" : "2B3142"
        titleFg := isSel ? "FFB830" : "D8DEE9"

        ; Outer border box + inner dark card background
        borderCtrl := SwitcherGui.AddText("x" cx " y" cy " w" cardW " h" cardH " Background" borderBg)
        innerCtrl := SwitcherGui.AddText("x" (cx + 3) " y" (cy + 3) " w" (cardW - 6) " h" (cardH - 6) " Background1F2430")

        SwitcherGui.SetFont("s9 Bold c" titleFg, "Segoe UI")
        titleCtrl := SwitcherGui.AddText("x" (cx + pad) " y" (cy + 5) " w" thumbW " h" titleH " Background1F2430 +0x200", title)

        ; Placeholder defining the exact live thumbnail slot
        slotCtrl := SwitcherGui.AddText("x" (cx + pad) " y" (cy + titleH + 6) " w" thumbW " h" thumbH " Background11131A")

        SwitcherCards.Push({
            hwnd: hwnd,
            border: borderCtrl,
            inner: innerCtrl,
            title: titleCtrl,
            slot: slotCtrl
        })
    }

    SwitcherGui.Show("w" guiW " h" guiH " NoActivate Hide")

    ; Center inside the Main Stage in physical pixels
    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", SwitcherGui.Hwnd, "ptr", rect)
    physW := NumGet(rect, 8, "int") - NumGet(rect, 0, "int")
    physH := NumGet(rect, 12, "int") - NumGet(rect, 4, "int")
    posX := target.x + Round((target.w - physW) / 2)
    posY := target.y + Round((target.h - physH) / 2)

    DllCall("SetWindowPos", "ptr", SwitcherGui.Hwnd, "ptr", -1
        , "int", posX, "int", posY, "int", 0, "int", 0
        , "uint", 0x0051) ; SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW

    ; Register live hardware-accelerated DWM thumbnails for each Main Stage window
    for card in SwitcherCards {
        RegisterCardThumbnail(SwitcherGui.Hwnd, card.hwnd, card.slot.Hwnd)
    }
}

RegisterCardThumbnail(destHwnd, srcHwnd, slotHwnd) {
    global SwitcherThumbs

    hThumb := 0
    hr := DllCall("dwmapi\DwmRegisterThumbnail", "ptr", destHwnd, "ptr", srcHwnd, "ptr*", &hThumb, "int")
    if (hr != 0 || !hThumb)
        return

    SwitcherThumbs.Push(hThumb)

    ; Get exact physical client coordinates of the slot control inside destHwnd
    slotRect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", slotHwnd, "ptr", slotRect)
    DllCall("MapWindowPoints", "ptr", 0, "ptr", destHwnd, "ptr", slotRect, "uint", 2)

    dstL := NumGet(slotRect, 0, "int")
    dstT := NumGet(slotRect, 4, "int")
    dstR := NumGet(slotRect, 8, "int")
    dstB := NumGet(slotRect, 12, "int")
    dstW := dstR - dstL
    dstH := dstB - dstT

    ; Preserve source window aspect ratio inside the thumbnail slot
    srcSize := Buffer(8, 0)
    if (DllCall("dwmapi\DwmQueryThumbnailSourceSize", "ptr", hThumb, "ptr", srcSize, "int") = 0) {
        srcW := NumGet(srcSize, 0, "int")
        srcH := NumGet(srcSize, 4, "int")
        if (srcW > 0 && srcH > 0 && dstW > 0 && dstH > 0) {
            scale := Min(dstW / srcW, dstH / srcH)
            fitW := Round(srcW * scale)
            fitH := Round(srcH * scale)
            dstL += Round((dstW - fitW) / 2)
            dstT += Round((dstH - fitH) / 2)
            dstR := dstL + fitW
            dstB := dstT + fitH
        }
    }

    ; DWM_THUMBNAIL_PROPERTIES is 1-byte packed (45 bytes total):
    ; 0: dwFlags (UInt), 4: rcDestination (16B), 20: rcSource (16B),
    ; 36: opacity (UChar), 37: fVisible (Int), 41: fSourceClientAreaOnly (Int)
    ; DWM_TNP_RECTDESTINATION (0x1) | DWM_TNP_OPACITY (0x4) | DWM_TNP_VISIBLE (0x8) | DWM_TNP_SOURCECLIENTAREAONLY (0x10)
    props := Buffer(45, 0)
    NumPut("uint", 0x1D, props, 0)
    NumPut("int", dstL, "int", dstT, "int", dstR, "int", dstB, props, 4)
    NumPut("uchar", 255, props, 36)
    NumPut("int", 1, props, 37)
    NumPut("int", 0, props, 41)

    DllCall("dwmapi\DwmUpdateThumbnailProperties", "ptr", hThumb, "ptr", props, "int")
}

UpdateStageSwitcherSelection() {
    global SwitcherCards, StageCycleIdx
    for i, card in SwitcherCards {
        isSel := (i = StageCycleIdx)
        card.border.Opt("+Background" (isSel ? "FFB830" : "2B3142"))
        card.border.Redraw()
        card.inner.Redraw()
        card.title.SetFont("s9 Bold c" (isSel ? "FFB830" : "D8DEE9"), "Segoe UI")
        card.title.Redraw()
        card.slot.Redraw()
    }
}

HideStageSwitcherHud() {
    global SwitcherGui, SwitcherCards, SwitcherThumbs
    for hThumb in SwitcherThumbs {
        try DllCall("dwmapi\DwmUnregisterThumbnail", "ptr", hThumb)
    }
    SwitcherThumbs := []
    SwitcherCards := []
    if IsObject(SwitcherGui) {
        try SwitcherGui.Destroy()
        SwitcherGui := ""
    }
}

ShowModeFlash(label, glyph, accentHex := "60A5FA") {
    global FlashGui

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

    if IsObject(FlashGui) {
        try FlashGui.Destroy()
    }

    ; Click-through, non-activating pill banner near top-center of Main Stage
    FlashGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000020")
    FlashGui.BackColor := "181B24"
    FlashGui.MarginX := 18
    FlashGui.MarginY := 10
    ApplyWin11RoundedCorners(FlashGui.Hwnd)

    FlashGui.SetFont("s14 c" accentHex, "Segoe Fluent Icons")
    FlashGui.AddText("xm ym +0x200", glyph)
    FlashGui.SetFont("s12 Bold c" accentHex, "Segoe UI")
    FlashGui.AddText("x+10 yp +0x200", label)

    FlashGui.Show("AutoSize NoActivate Hide")
    WinSetTransparent(230, FlashGui.Hwnd)

    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", FlashGui.Hwnd, "ptr", rect)
    guiW := NumGet(rect, 8, "int") - NumGet(rect, 0, "int")
    posX := target.x + Round((target.w - guiW) / 2)
    posY := target.y + 44

    DllCall("SetWindowPos", "ptr", FlashGui.Hwnd, "ptr", -1
        , "int", posX, "int", posY, "int", 0, "int", 0
        , "uint", 0x0051) ; SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW

    SetTimer(HideModeFlash, -900)
}

HideModeFlash() {
    global FlashGui
    if IsObject(FlashGui) {
        try FlashGui.Destroy()
        FlashGui := ""
    }
}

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
            A_TrayMenu.Insert("6&", CONFLICT_MENU_LABEL, (*) => OverwriteAutoStartPrompt(false))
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

    ; Snap to target region in physical pixels & immediately arm Main Stage mode
    DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
        , "int", target.x, "int", target.y, "int", target.w, "int", target.h
        , "uint", SWP_FLAGS)

    global GlobalOverride, LastFocusInStage
    GlobalOverride := false
    LastFocusInStage := true
    ShowNotice("Main Stage Borderless ON (" target.w "x" target.h " @ X=" target.x ")")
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
    StatusEdit := StatusGui.AddEdit("w680 r22 ReadOnly -Wrap +HScroll", "Checking FancyZones...")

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
