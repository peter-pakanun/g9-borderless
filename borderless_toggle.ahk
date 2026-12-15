#Requires AutoHotkey v2.0
#SingleInstance Force
;@Ahk2Exe-SetMainIcon app.ico
;@Ahk2Exe-SetProductName PoE2 21.5:9 Borderless & FancyZones Helper

; Use physical pixels regardless of Windows DPI scaling (e.g. 150%)
DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")

; AHK-managed PowerToys FancyZones profile (single source of truth)
MANAGED_PROFILE_NAME := "PoE2 21.5:9 (AHK Managed)"
MANAGED_PROFILE_UUID := "{706F6532-2159-4148-8B00-000000003440}"

; Persistent user settings (works identically in Script and Packed EXE modes)
SETTINGS_DIR := A_AppData "\PoE2Borderless"
SETTINGS_INI := SETTINGS_DIR "\settings.ini"

; Auto-start shortcut path (shell:startup)
STARTUP_LNK := A_Startup "\PoE2 Borderless Toggle.lnk"
CONFLICT_MENU_LABEL := "Overwrite Auto-Start to Current Mode"

; --- Configurable Settings (loaded from settings.ini) ---
; Exact 21.5:9 (3440x1440) for Path of Exile 2 (no letterbox/pillarbox).
; Scales cleanly 4:3 (0.75x) down to 2580x1080 for streaming/encoding.
global TARGET_W := 3440
global TARGET_H := 1440
global CENTER_MODE := "monitor"          ; "monitor" | "workarea"
global StageAltTabEnabled := true
global PreviewSize := "Normal"           ; "Normal" | "Compact"
global AutoStageEnabled := true
; Array of { proc: "Name.exe", borderless: true/false }
global AutoStageRules := [
    { proc: "PathOfExileSteam.exe", borderless: true },
    { proc: "PathOfExile.exe", borderless: true }
]
global HkBorderless := "F13"
global HkGlobal := "F14"
global HkFancyZones := "^+!f"

; Tracks currently registered dynamic hotkeys so Settings can rebind cleanly
global RegHkBorderless := ""
global RegHkGlobal := ""
global RegHkFancyZones := ""

; --- Runtime State ---
global SavedWindows := Map()
global AutoStagedHwnds := Map()
global PendingAutoStage := Map()
global StatusGui := ""
global StatusEdit := ""
global SettingsGui := ""
global ConflictMenuShown := false

; Live Windows Accent Colors (loaded from Windows AccentPalette & updated on WM_DWMCOLORIZATIONCOLORCHANGED)
global AccentTextHex := "FFB830"
global AccentBorderHex := "FFB830"

; Main Stage Alt+Tab state
global GlobalOverride := false
global LastFocusInStage := false
global StageCycleActive := false
global StageCycleList := []
global StageCycleIdx := 1
global StageHoverIdx := 0
global SwitcherMouseOriginX := 0
global SwitcherMouseOriginY := 0
global SwitcherMouseMoved := false
global SwitcherGui := ""
global SwitcherCards := []
global SwitcherThumbs := []
global SwitcherCtrlToIdx := Map()
global FlashGui := ""

; Load persisted settings and live Windows Accent color before building UI
LoadSettings()
InitAccentColorWatcher()

; --- Tray Icon & Clean Custom-Only Tray Menu ---
ICON_PATH := A_ScriptDir "\app.ico"
if A_IsCompiled {
    TraySetIcon(A_ScriptFullPath, 1)
} else if FileExist(ICON_PATH) {
    TraySetIcon(ICON_PATH)
}

A_IconTip := "PoE2 21.5:9 Borderless & FancyZones Helper (" (A_IsCompiled ? "Packed EXE" : "Script") ")"

RebuildTrayMenu()

; Check for Script vs. Packed EXE startup conflicts on launch
InitAutoStart()

; Register configurable hotkeys
RegisterUserHotkeys()

; Hook foreground window changes to detect entering/leaving Main Stage
InitFocusHook()

; Hover-to-highlight for Main Stage Alt+Tab preview cards
OnMessage(0x0200, OnSwitcherMouseMove)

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
; Tray Menu
; ============================================================================

RebuildTrayMenu() {
    global MANAGED_PROFILE_NAME, CONFLICT_MENU_LABEL, ConflictMenuShown, HkFancyZones

    A_TrayMenu.Delete()
    fzLabel := "Check FancyZones Status (" FormatHotkeyDisplay(HkFancyZones) ")"
    A_TrayMenu.Add(fzLabel, (*) => ShowFancyZonesGui("Check"))
    A_TrayMenu.Add("Sync '" MANAGED_PROFILE_NAME "' Profile", (*) => ShowFancyZonesGui("Sync"))
    A_TrayMenu.Add() ; separator
    A_TrayMenu.Add("Settings...", (*) => ShowSettingsGui())

    state := GetAutoStartState()
    if (state.status = "conflict") {
        A_TrayMenu.Add(CONFLICT_MENU_LABEL, (*) => OverwriteAutoStartPrompt(false))
        ConflictMenuShown := true
    } else {
        ConflictMenuShown := false
    }

    A_TrayMenu.Add() ; separator
    A_TrayMenu.Add("Reload", (*) => Reload())
    A_TrayMenu.Add("Exit", (*) => ExitApp())
    A_TrayMenu.Default := "Settings..."
}

; ============================================================================
; Settings Persistence & Dynamic Hotkey Registration
; ============================================================================

ParseAutoStageRules(rulesStr) {
    rules := []
    for rawEntry in StrSplit(rulesStr, "|") {
        entry := Trim(rawEntry)
        if (entry = "")
            continue
        parts := StrSplit(entry, ":")
        proc := Trim(parts[1])
        if (proc = "")
            continue
        borderless := (parts.Length >= 2) ? (Trim(parts[2]) != "0") : true
        rules.Push({ proc: proc, borderless: borderless })
    }
    return rules
}

SerializeAutoStageRules(rules) {
    out := ""
    for i, r in rules
        out .= (i > 1 ? "|" : "") r.proc ":" (r.borderless ? "1" : "0")
    return out
}

LoadSettings() {
    global SETTINGS_INI, TARGET_W, TARGET_H, CENTER_MODE, StageAltTabEnabled, PreviewSize
    global AutoStageEnabled, AutoStageRules
    global HkBorderless, HkGlobal, HkFancyZones

    if !FileExist(SETTINGS_INI)
        return

    wVal := IniRead(SETTINGS_INI, "General", "TargetW", TARGET_W)
    hVal := IniRead(SETTINGS_INI, "General", "TargetH", TARGET_H)
    if (IsInteger(wVal) && Integer(wVal) >= 640)
        TARGET_W := Integer(wVal)
    if (IsInteger(hVal) && Integer(hVal) >= 480)
        TARGET_H := Integer(hVal)

    CENTER_MODE        := IniRead(SETTINGS_INI, "General", "CenterMode", CENTER_MODE)
    StageAltTabEnabled := IniRead(SETTINGS_INI, "General", "MainStageAltTab", "1") = "1"
    PreviewSize        := IniRead(SETTINGS_INI, "General", "PreviewSize", PreviewSize)
    AutoStageEnabled   := IniRead(SETTINGS_INI, "AutoStage", "Enabled", "1") = "1"
    HkBorderless       := IniRead(SETTINGS_INI, "Hotkeys", "Borderless", HkBorderless)
    HkGlobal           := IniRead(SETTINGS_INI, "Hotkeys", "Global", HkGlobal)
    HkFancyZones       := IniRead(SETTINGS_INI, "Hotkeys", "FancyZones", HkFancyZones)

    rawRules := IniRead(SETTINGS_INI, "AutoStage", "Rules", "")
    if (rawRules != "") {
        AutoStageRules := ParseAutoStageRules(rawRules)
    } else {
        ; Migrate legacy comma-separated Apps list if present
        legacyApps := IniRead(SETTINGS_INI, "AutoStage", "Apps", "")
        if (legacyApps != "") {
            migrated := []
            for rawItem in StrSplit(legacyApps, ",") {
                p := Trim(rawItem)
                if (p = "")
                    continue
                ; Keep custom-chrome browsers non-borderless by default on migration
                isCustomChrome := (StrLower(p) = "zen.exe" || StrLower(p) = "firefox.exe"
                    || StrLower(p) = "chrome.exe" || StrLower(p) = "msedge.exe" || StrLower(p) = "brave.exe")
                migrated.Push({ proc: p, borderless: !isCustomChrome })
            }
            if (migrated.Length > 0)
                AutoStageRules := migrated
        }
    }

    if (CENTER_MODE != "monitor" && CENTER_MODE != "workarea")
        CENTER_MODE := "monitor"
    if (PreviewSize != "Normal" && PreviewSize != "Compact")
        PreviewSize := "Normal"
}

SaveSettings() {
    global SETTINGS_DIR, SETTINGS_INI, TARGET_W, TARGET_H, CENTER_MODE, StageAltTabEnabled, PreviewSize
    global AutoStageEnabled, AutoStageRules
    global HkBorderless, HkGlobal, HkFancyZones

    if !DirExist(SETTINGS_DIR)
        DirCreate(SETTINGS_DIR)

    IniWrite(TARGET_W, SETTINGS_INI, "General", "TargetW")
    IniWrite(TARGET_H, SETTINGS_INI, "General", "TargetH")
    IniWrite(CENTER_MODE, SETTINGS_INI, "General", "CenterMode")
    IniWrite(StageAltTabEnabled ? "1" : "0", SETTINGS_INI, "General", "MainStageAltTab")
    IniWrite(PreviewSize, SETTINGS_INI, "General", "PreviewSize")
    IniWrite(AutoStageEnabled ? "1" : "0", SETTINGS_INI, "AutoStage", "Enabled")
    IniWrite(SerializeAutoStageRules(AutoStageRules), SETTINGS_INI, "AutoStage", "Rules")
    IniWrite(HkBorderless, SETTINGS_INI, "Hotkeys", "Borderless")
    IniWrite(HkGlobal, SETTINGS_INI, "Hotkeys", "Global")
    IniWrite(HkFancyZones, SETTINGS_INI, "Hotkeys", "FancyZones")
}

RegisterUserHotkeys() {
    global HkBorderless, HkGlobal, HkFancyZones
    global RegHkBorderless, RegHkGlobal, RegHkFancyZones

    HotIf() ; Global context

    ; Unregister previously active hotkeys
    if (RegHkBorderless != "")
        try Hotkey(RegHkBorderless, "Off")
    if (RegHkGlobal != "")
        try Hotkey(RegHkGlobal, "Off")
    if (RegHkFancyZones != "")
        try Hotkey(RegHkFancyZones, "Off")

    RegHkBorderless := ""
    RegHkGlobal := ""
    RegHkFancyZones := ""

    errors := []
    if (HkBorderless != "") {
        try {
            Hotkey(HkBorderless, (*) => ToggleBorderless(), "On")
            RegHkBorderless := HkBorderless
        } catch as err {
            errors.Push("Borderless hotkey '" HkBorderless "': " err.Message)
        }
    }
    if (HkGlobal != "") {
        try {
            Hotkey(HkGlobal, (*) => ToggleGlobalStageHotkey(), "On")
            RegHkGlobal := HkGlobal
        } catch as err {
            errors.Push("Global hotkey '" HkGlobal "': " err.Message)
        }
    }
    if (HkFancyZones != "") {
        try {
            Hotkey(HkFancyZones, (*) => ShowFancyZonesGui("Check"), "On")
            RegHkFancyZones := HkFancyZones
        } catch as err {
            errors.Push("FancyZones hotkey '" HkFancyZones "': " err.Message)
        }
    }

    return errors
}

ParseHotkey(hkStr) {
    s := Trim(hkStr)
    res := { ctrl: false, alt: false, shift: false, win: false, key: "" }
    while (StrLen(s) > 1) {
        ch := SubStr(s, 1, 1)
        if (ch = "^") {
            res.ctrl := true
            s := SubStr(s, 2)
        } else if (ch = "!") {
            res.alt := true
            s := SubStr(s, 2)
        } else if (ch = "+") {
            res.shift := true
            s := SubStr(s, 2)
        } else if (ch = "#") {
            res.win := true
            s := SubStr(s, 2)
        } else {
            break
        }
    }
    res.key := s
    return res
}

BuildHotkey(ctrl, alt, shift, win, key) {
    k := Trim(key)
    if (k = "")
        return ""
    mods := ""
    if ctrl
        mods .= "^"
    if shift
        mods .= "+"
    if alt
        mods .= "!"
    if win
        mods .= "#"
    return mods k
}

FormatHotkeyDisplay(hkStr) {
    if (hkStr = "")
        return "None"
    p := ParseHotkey(hkStr)
    parts := []
    if p.ctrl
        parts.Push("Ctrl")
    if p.alt
        parts.Push("Alt")
    if p.shift
        parts.Push("Shift")
    if p.win
        parts.Push("Win")
    parts.Push(StrLen(p.key) = 1 ? StrUpper(p.key) : p.key)

    out := ""
    for i, part in parts
        out .= (i > 1 ? "+" : "") part
    return out
}

GetHotkeyChoices() {
    keys := []
    Loop 24
        keys.Push("F" A_Index)
    for ch in StrSplit("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        keys.Push(ch)
    for extra in ["Space", "Tab", "Insert", "Delete", "Home", "End", "PgUp", "PgDn", "Pause", "ScrollLock"]
        keys.Push(extra)
    return keys
}

; ============================================================================
; Settings UI
; ============================================================================

GetStageResolutionPresetIdx(w, h) {
    if (w = 3440 && h = 1440)
        return 1
    if (w = 3360 && h = 1440)
        return 2
    if (w = 2560 && h = 1440)
        return 3
    if (w = 1920 && h = 1080)
        return 4
    if (w = 5160 && h = 2160)
        return 5
    if (w = 3840 && h = 2160)
        return 6
    return 7
}

OnStagePresetChanged(ddlPreset, edW, edH) {
    switch ddlPreset.Value {
        case 1: edW.Value := "3440", edH.Value := "1440"
        case 2: edW.Value := "3360", edH.Value := "1440"
        case 3: edW.Value := "2560", edH.Value := "1440"
        case 4: edW.Value := "1920", edH.Value := "1080"
        case 5: edW.Value := "5160", edH.Value := "2160"
        case 6: edW.Value := "3840", edH.Value := "2160"
    }
}

ShowSettingsGui() {
    global SettingsGui, TARGET_W, TARGET_H, StageAltTabEnabled, PreviewSize, CENTER_MODE
    global AutoStageEnabled, AutoStageRules
    global HkBorderless, HkGlobal, HkFancyZones

    if IsObject(SettingsGui) {
        try SettingsGui.Destroy()
    }

    SettingsGui := Gui("+AlwaysOnTop -MinimizeBox", "PoE2 21.5:9 - Settings")
    SettingsGui.SetFont("s9", "Segoe UI")
    SettingsGui.MarginX := 16
    SettingsGui.MarginY := 14

    ; --- Behavior & Startup ---
    autoState := GetAutoStartState()
    hasConflict := (autoState.status = "conflict")
    behH := hasConflict ? 244 : 216

    SettingsGui.SetFont("s9 Bold", "Segoe UI")
    gbBeh := SettingsGui.AddGroupBox("x16 y14 w476 h" behH, "Behavior, Stage Size & Startup")
    SettingsGui.SetFont("s9 Norm", "Segoe UI")

    cbStage := SettingsGui.AddCheckbox("x30 y38 Checked" (StageAltTabEnabled ? 1 : 0), "Enable Main Stage Alt+Tab (restrict Alt+Tab to Main Stage windows)")
    cbAuto := SettingsGui.AddCheckbox("x30 y+10 Checked" (autoState.status != "disabled" ? 1 : 0), "Start with Windows (" (A_IsCompiled ? "Packed EXE" : "Script") ")")

    if hasConflict {
        SettingsGui.SetFont("s8 cD97706", "Segoe UI")
        SettingsGui.AddText("x50 y+4 w290", "Conflict: currently points to " autoState.existing.mode)
        SettingsGui.SetFont("s9 Norm cDefault", "Segoe UI")
        btnFixAuto := SettingsGui.AddButton("x+8 yp-4 w110 h24", "Overwrite Now")
        btnFixAuto.OnEvent("Click", (*) => (WriteAutoStartShortcut(), ShowSettingsGui()))
    }

    presets := [
        "3440 x 1440  (PoE 2 21.5:9 on 49`" 32:9)",
        "3360 x 1440  (21:9 on 49`" 32:9)",
        "2560 x 1440  (16:9 on 34`" 21.5:9 / 49`" 32:9)",
        "1920 x 1080  (16:9 on 21:9 1080p)",
        "5160 x 2160  (21.5:9 on 57`" 32:9)",
        "3840 x 2160  (16:9 on 57`" 32:9)",
        "Custom"
    ]
    SettingsGui.AddText("x30 y+14 w135 +0x200", "Main Stage Preset:")
    ddlPreset := SettingsGui.AddDropDownList("x+8 yp-2 w260 Choose" GetStageResolutionPresetIdx(TARGET_W, TARGET_H), presets)

    SettingsGui.AddText("x30 y+10 w135 +0x200", "Stage Width x Height:")
    edStageW := SettingsGui.AddEdit("x+8 yp-2 w70 Number", TARGET_W)
    SettingsGui.AddText("x+6 yp+2 w12 Center", "x")
    edStageH := SettingsGui.AddEdit("x+6 yp-2 w70 Number", TARGET_H)
    ddlPreset.OnEvent("Change", (*) => OnStagePresetChanged(ddlPreset, edStageW, edStageH))

    SettingsGui.AddText("x30 y+10 w135 +0x200", "Alt+Tab Preview Size:")
    ddlSize := SettingsGui.AddDropDownList("x+8 yp-2 w130 Choose" (PreviewSize = "Normal" ? 1 : 2), ["Normal", "Compact"])

    SettingsGui.AddText("x30 y+10 w135 +0x200", "Taskbar Center Mode:")
    ddlCenter := SettingsGui.AddDropDownList("x+8 yp-2 w225 Choose" (CENTER_MODE = "monitor" ? 1 : 2), ["Monitor Center (Curved G9)", "Working Area (Equal Sidebars)"])

    ; --- Auto-Stage on Launch (Table with per-app Borderless checkbox) ---
    gbBeh.GetPos(&bx, &by, &bw, &bh)
    asTop := by + bh + 14

    SettingsGui.SetFont("s9 Bold", "Segoe UI")
    gbAutoStage := SettingsGui.AddGroupBox("x16 y" asTop " w476 h204", "Auto-Stage on Launch")
    SettingsGui.SetFont("s9 Norm", "Segoe UI")

    cbAutoStage := SettingsGui.AddCheckbox("x30 y" (asTop + 24) " Checked" (AutoStageEnabled ? 1 : 0), "Auto-snap listed apps to Main Stage on launch (check = strip borders)")

    lvRules := SettingsGui.AddListView("x30 y+8 w448 r5 Checked Grid -Multi", ["Borderless", "Process (.exe)"])
    for r in AutoStageRules {
        lvRules.Add(r.borderless ? "Check" : "", "", r.proc)
    }
    lvRules.ModifyCol(1, 82)
    lvRules.ModifyCol(2, 344)

    edNewProc := SettingsGui.AddEdit("x30 y+8 w210")
    SendMessage(0x1501, 1, StrPtr("e.g. zen.exe"), edNewProc.Hwnd) ; EM_SETCUEBANNER placeholder
    cbNewBorderless := SettingsGui.AddCheckbox("x+8 yp+4 Checked", "Borderless")
    btnAddRule := SettingsGui.AddButton("x+8 yp-5 w64 h25", "Add")
    btnDelRule := SettingsGui.AddButton("x+6 yp w72 h25", "Remove")

    btnAddRule.OnEvent("Click", (*) => AddAutoStageRow(lvRules, edNewProc, cbNewBorderless))
    btnDelRule.OnEvent("Click", (*) => RemoveAutoStageRow(lvRules))

    ; --- Hotkeys ---
    gbAutoStage.GetPos(&ax, &ay, &aw, &ah)
    hkTop := ay + ah + 14

    SettingsGui.SetFont("s9 Bold", "Segoe UI")
    gbHk := SettingsGui.AddGroupBox("x16 y" hkTop " w476 h138", "Hotkeys (Modifiers + Key)")
    SettingsGui.SetFont("s9 Norm", "Segoe UI")

    keyChoices := GetHotkeyChoices()
    rowB := AddHotkeyRow(SettingsGui, "Borderless Stage:", HkBorderless, keyChoices, 30, "y" (hkTop + 28))
    rowG := AddHotkeyRow(SettingsGui, "Global / Stage:", HkGlobal, keyChoices, 30, "y+12")
    rowF := AddHotkeyRow(SettingsGui, "FancyZones Check:", HkFancyZones, keyChoices, 30, "y+12")

    ; --- Footer Buttons ---
    gbHk.GetPos(&hx, &hy, &hw, &hh)
    btnSave := SettingsGui.AddButton("x16 y" (hy + hh + 14) " w130 h30 Default", "Save && Apply")
    btnCancel := SettingsGui.AddButton("x+10 yp w90 h30", "Cancel")

    btnSave.OnEvent("Click", (*) => ApplySettingsFromGui(cbStage, cbAuto, edStageW, edStageH, ddlSize, ddlCenter, cbAutoStage, lvRules, rowB, rowG, rowF))
    btnCancel.OnEvent("Click", (*) => SettingsGui.Destroy())
    SettingsGui.OnEvent("Escape", (*) => SettingsGui.Destroy())

    SettingsGui.Show("AutoSize Center")
}

AddAutoStageRow(lv, edProc, cbBorderless) {
    proc := Trim(edProc.Value)
    if (proc = "")
        return
    if !RegExMatch(proc, "i)\.exe$")
        proc .= ".exe"

    ; Prevent duplicate process names
    Loop lv.GetCount() {
        if (StrLower(lv.GetText(A_Index, 2)) = StrLower(proc)) {
            lv.Modify(A_Index, cbBorderless.Value ? "Check Select Focus" : "-Check Select Focus")
            edProc.Value := ""
            return
        }
    }

    lv.Add(cbBorderless.Value ? "Check" : "", "", proc)
    edProc.Value := ""
}

RemoveAutoStageRow(lv) {
    sel := lv.GetNext(0, "Focused")
    if !sel
        sel := lv.GetNext(0)
    if sel
        lv.Delete(sel)
}

AddHotkeyRow(g, label, currentHk, keyChoices, xPos, yOpt) {
    p := ParseHotkey(currentHk)
    g.AddText("x" xPos " " yOpt " w115 +0x200", label)
    cbCtrl  := g.AddCheckbox("x+6 yp+2 w44 Checked" (p.ctrl ? 1 : 0), "Ctrl")
    cbAlt   := g.AddCheckbox("x+4 yp w40 Checked" (p.alt ? 1 : 0), "Alt")
    cbShift := g.AddCheckbox("x+4 yp w48 Checked" (p.shift ? 1 : 0), "Shift")
    cbWin   := g.AddCheckbox("x+4 yp w44 Checked" (p.win ? 1 : 0), "Win")
    cmbKey  := g.AddComboBox("x+8 yp-3 w115", keyChoices)
    cmbKey.Text := StrLen(p.key) = 1 ? StrUpper(p.key) : p.key
    return { ctrl: cbCtrl, alt: cbAlt, shift: cbShift, win: cbWin, key: cmbKey }
}

ApplySettingsFromGui(cbStage, cbAuto, edStageW, edStageH, ddlSize, ddlCenter, cbAutoStage, lvRules, rowB, rowG, rowF) {
    global SettingsGui, TARGET_W, TARGET_H, StageAltTabEnabled, GlobalOverride, PreviewSize, CENTER_MODE
    global AutoStageEnabled, AutoStageRules
    global HkBorderless, HkGlobal, HkFancyZones

    wNum := IsInteger(Trim(edStageW.Value)) ? Integer(Trim(edStageW.Value)) : 0
    hNum := IsInteger(Trim(edStageH.Value)) ? Integer(Trim(edStageH.Value)) : 0
    if (wNum < 640 || hNum < 480) {
        MsgBox("Main Stage Width must be >= 640 and Height must be >= 480.", "Invalid Stage Resolution", "Icon!")
        return
    }

    newB := BuildHotkey(rowB.ctrl.Value, rowB.alt.Value, rowB.shift.Value, rowB.win.Value, rowB.key.Text)
    newG := BuildHotkey(rowG.ctrl.Value, rowG.alt.Value, rowG.shift.Value, rowG.win.Value, rowG.key.Text)
    newF := BuildHotkey(rowF.ctrl.Value, rowF.alt.Value, rowF.shift.Value, rowF.win.Value, rowF.key.Text)

    ; Warn against Windows 11's built-in HDR toggle shortcut (Win+Alt+B)
    for hk in [newB, newG, newF] {
        if (StrLower(hk) = "!#b") {
            res := MsgBox("Win+Alt+B is Windows 11's built-in HDR toggle shortcut and will switch HDR on/off.`n`nUse it anyway?", "HDR Shortcut Warning", "YesNo Icon!")
            if (res != "Yes")
                return
        }
    }

    ; Check duplicate hotkeys
    if ((newB != "" && (StrLower(newB) = StrLower(newG) || StrLower(newB) = StrLower(newF)))
        || (newG != "" && StrLower(newG) = StrLower(newF))) {
        MsgBox("Two actions cannot share the same hotkey.", "Duplicate Hotkey", "Icon!")
        return
    }

    ; Apply settings
    StageAltTabEnabled := (cbStage.Value = 1)
    if !StageAltTabEnabled
        CancelStageAltTab()
    else
        GlobalOverride := false

    TARGET_W := wNum
    TARGET_H := hNum
    PreviewSize := ddlSize.Text
    CENTER_MODE := (ddlCenter.Value = 1) ? "monitor" : "workarea"
    AutoStageEnabled := (cbAutoStage.Value = 1)

    newRules := []
    Loop lvRules.GetCount() {
        idx := A_Index
        proc := Trim(lvRules.GetText(idx, 2))
        if (proc != "") {
            isChecked := (lvRules.GetNext(idx - 1, "Checked") = idx)
            newRules.Push({ proc: proc, borderless: isChecked })
        }
    }
    AutoStageRules := newRules

    HkBorderless := newB
    HkGlobal := newG
    HkFancyZones := newF

    errs := RegisterUserHotkeys()
    if (errs.Length > 0) {
        errMsg := "Could not register one or more hotkeys:`n`n"
        for e in errs
            errMsg .= "- " e "`n"
        MsgBox(errMsg, "Hotkey Error", "Icon!")
        return
    }

    ; Apply auto-start checkbox state
    autoState := GetAutoStartState()
    if (cbAuto.Value = 1) {
        if (autoState.status = "disabled") {
            WriteAutoStartShortcut(true)
        } else if (autoState.status = "conflict") {
            OverwriteAutoStartPrompt(false)
        }
    } else if (autoState.status != "disabled") {
        RemoveAutoStartShortcut(true)
    }

    SaveSettings()
    RebuildTrayMenu()
    SettingsGui.Destroy()
    ShowModeFlash("Settings Saved", Chr(0xE73E), "4ADE80", 1100)
}

; ============================================================================
; Windows Accent Color Detection & Live Change Watcher
; ============================================================================

InitAccentColorWatcher() {
    RefreshWindowsAccentColor()
    ; WM_DWMCOLORIZATIONCOLORCHANGED (0x0320) & WM_SETTINGCHANGE (0x001A)
    OnMessage(0x0320, OnAccentColorChanged)
    OnMessage(0x001A, OnSettingChanged)
}

OnAccentColorChanged(wParam, lParam, msg, hwnd) {
    SetTimer(RefreshWindowsAccentColor, -50)
}

OnSettingChanged(wParam, lParam, msg, hwnd) {
    if (lParam && StrGet(lParam) = "ImmersiveColorSet")
        SetTimer(RefreshWindowsAccentColor, -50)
}

EnsureReadableOnDark(hexRgb) {
    r := Integer("0x" SubStr(hexRgb, 1, 2))
    g := Integer("0x" SubStr(hexRgb, 3, 2))
    b := Integer("0x" SubStr(hexRgb, 5, 2))
    ; Perceived luminance (0..255); lift very dark accents so text stays legible on #181B24
    luma := 0.299 * r + 0.587 * g + 0.114 * b
    if (luma < 80) {
        boost := (luma < 10) ? 110 : Min(2.6, 105 / luma)
        if (luma < 10) {
            r := Min(255, r + boost), g := Min(255, g + boost), b := Min(255, b + boost)
        } else {
            r := Min(255, Round(r * boost)), g := Min(255, Round(g * boost)), b := Min(255, Round(b * boost))
        }
    }
    return Format("{:02X}{:02X}{:02X}", r, g, b)
}

RefreshWindowsAccentColor() {
    global AccentTextHex, AccentBorderHex, StageCycleActive

    ; Prefer Windows 11's AccentPalette (Slot 0 = AccentLight3 for dark-mode text/icons,
    ; Slot 1 = AccentLight2 for dark-mode borders) so deep/dark accent colors stay vivid.
    try {
        pal := RegRead("HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Accent", "AccentPalette")
        if (StrLen(pal) >= 16) {
            light3 := SubStr(pal, 1, 6)  ; Slot 0: RRGGBB
            light2 := SubStr(pal, 9, 6)  ; Slot 1: RRGGBB
            AccentTextHex := EnsureReadableOnDark(light3)
            AccentBorderHex := EnsureReadableOnDark(light2)
            if StageCycleActive
                UpdateStageSwitcherSelection()
            return
        }
    }

    ; Fallback to DWM AccentColor (ABGR little-endian DWORD)
    try {
        ac := RegRead("HKCU\SOFTWARE\Microsoft\Windows\DWM", "AccentColor")
        r := ac & 0xFF
        g := (ac >> 8) & 0xFF
        b := (ac >> 16) & 0xFF
        hex := EnsureReadableOnDark(Format("{:02X}{:02X}{:02X}", r, g, b))
        AccentTextHex := hex
        AccentBorderHex := hex
    }
}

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
    global StageAltTabEnabled, GlobalOverride, LastFocusInStage, StageCycleActive, AccentTextHex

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

    ; Auto-Stage listed apps (e.g. PoE 2) the first time their window takes focus
    if MaybeAutoStageWindow(hwnd)
        return

    nowInStage := IsMainStageWindow(hwnd)

    if (nowInStage = LastFocusInStage)
        return

    LastFocusInStage := nowInStage

    if !StageAltTabEnabled
        return

    if !nowInStage {
        if !GlobalOverride
            ShowModeFlash("Global", Chr(0xE774), "60A5FA", 900)
    } else {
        if GlobalOverride
            GlobalOverride := false
        ShowModeFlash("Main Stage", Chr(0xE7F4), AccentTextHex, 900)
    }
}

ToggleGlobalStageHotkey() {
    global StageAltTabEnabled, GlobalOverride, LastFocusInStage, AccentTextHex

    if !StageAltTabEnabled {
        ShowModeFlash("Global", Chr(0xE774), "60A5FA", 900)
        return
    }

    hwnd := WinExist("A")
    inStage := hwnd ? IsMainStageWindow(hwnd) : false
    LastFocusInStage := inStage

    if !inStage {
        ShowModeFlash("Global", Chr(0xE774), "60A5FA", 900)
        return
    }

    GlobalOverride := !GlobalOverride
    if GlobalOverride {
        CancelStageAltTab()
        ShowModeFlash("Global", Chr(0xE774), "60A5FA", 900)
    } else {
        ShowModeFlash("Main Stage", Chr(0xE7F4), AccentTextHex, 900)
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

    getLong := A_PtrSize = 8 ? "GetWindowLongPtr" : "GetWindowLong"
    exStyle := DllCall(getLong, "ptr", hwnd, "int", -20, "ptr")
    if ((exStyle & 0x00000080) && !(exStyle & 0x00040000)) ; WS_EX_TOOLWINDOW & !WS_EX_APPWINDOW
        return false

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
    global StageCycleActive, StageCycleList, StageCycleIdx, AccentTextHex

    isFirstPress := !StageCycleActive
    if isFirstPress {
        StageCycleList := GetMainStageWindows()
        if (StageCycleList.Length <= 1) {
            ShowModeFlash("Main Stage (1 window)", Chr(0xE7F4), AccentTextHex, 900)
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

SelectAndCommitStageCard(idx, *) {
    global StageCycleActive, StageCycleIdx
    if !StageCycleActive
        return
    StageCycleIdx := idx
    CommitStageAltTab()
}

OnSwitcherMouseMove(wParam, lParam, msg, hwnd) {
    global StageCycleActive, StageHoverIdx, SwitcherCtrlToIdx
    global SwitcherMouseOriginX, SwitcherMouseOriginY, SwitcherMouseMoved

    if !StageCycleActive
        return

    ; Ignore tiny mouse drift (< 12 px) after opening the switcher
    if !SwitcherMouseMoved {
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "ptr", pt)
        dx := Abs(NumGet(pt, 0, "int") - SwitcherMouseOriginX)
        dy := Abs(NumGet(pt, 4, "int") - SwitcherMouseOriginY)
        if (dx < 12 && dy < 12)
            return
        SwitcherMouseMoved := true
    }

    ; Mouse hover only updates the title/surface highlight, keeping Alt+Tab ring selection separate
    idx := SwitcherCtrlToIdx.Get(hwnd, 0)
    if (idx != StageHoverIdx) {
        StageHoverIdx := idx
        UpdateStageSwitcherSelection()
    }
}

ApplyWin11RoundedCorners(hwnd) {
    pref := 2 ; DWMWCP_ROUND
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "uint", 33, "int*", &pref, "uint", 4)
    dark := 1 ; DWMWA_USE_IMMERSIVE_DARK_MODE
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "uint", 20, "int*", &dark, "uint", 4)
}

ShowStageSwitcherHud() {
    global SwitcherGui, SwitcherCards, SwitcherThumbs, SwitcherCtrlToIdx, StageCycleList, StageCycleIdx
    global StageHoverIdx, SwitcherMouseOriginX, SwitcherMouseOriginY, SwitcherMouseMoved
    global PreviewSize, HkGlobal, AccentTextHex, AccentBorderHex

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()
    HideStageSwitcherHud()

    ; Snapshot initial cursor position so small mouse drift doesn't trigger hover
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "ptr", pt)
    SwitcherMouseOriginX := NumGet(pt, 0, "int")
    SwitcherMouseOriginY := NumGet(pt, 4, "int")
    SwitcherMouseMoved := false
    StageHoverIdx := 0

    ; "Normal" matches Windows 11 native Alt+Tab card scale; "Compact" is denser
    if (PreviewSize = "Compact") {
        maxCols := 4
        cardW := 320
        thumbW := 304
        thumbH := 140
        titleH := 26
        pad := 8
        gap := 14
        margin := 18
        titleFont := "s9"
        maxTitleChars := 36
    } else {
        maxCols := 3
        cardW := 500
        thumbW := 480
        thumbH := 220
        titleH := 30
        pad := 10
        gap := 18
        margin := 22
        titleFont := "s10"
        maxTitleChars := 54
    }

    cardH := titleH + thumbH + pad * 2
    headerH := 26

    ; Auto-clamp columns so the switcher always fits inside narrower 16:9 stages (e.g. 2560x1440 / 1920x1080)
    availLogicalW := Round(target.w / (A_ScreenDPI / 96.0)) - 40
    while (maxCols > 1 && (margin * 2 + maxCols * cardW + (maxCols - 1) * gap) > availLogicalW)
        maxCols -= 1

    count := StageCycleList.Length
    cols := Min(count, maxCols)
    rows := Ceil(count / maxCols)

    guiW := margin * 2 + cols * cardW + (cols - 1) * gap
    guiH := margin * 2 + headerH + 10 + rows * cardH + (rows - 1) * gap

    ; Non-activating (WS_EX_NOACTIVATE) but clickable like native Windows Alt+Tab
    SwitcherGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000")
    SwitcherGui.BackColor := "181B24"
    ApplyWin11RoundedCorners(SwitcherGui.Hwnd)

    SwitcherGui.SetFont("s9 Bold c" AccentTextHex, "Segoe UI")
    headerText := "MAIN STAGE  (Alt+Tab  •  Click to Switch  •  " FormatHotkeyDisplay(HkGlobal) " Global)"
    SwitcherGui.AddText("x" margin " y" margin " w" (guiW - margin * 2) " h" headerH " +0x200", headerText)

    SwitcherCards := []
    SwitcherThumbs := []
    SwitcherCtrlToIdx := Map()

    for i, hwnd in StageCycleList {
        col := Mod(i - 1, maxCols)
        row := (i - 1) // maxCols
        cx := margin + col * (cardW + gap)
        cy := margin + headerH + 10 + row * (cardH + gap)

        title := ""
        try title := WinGetTitle(hwnd)
        if (StrLen(title) > maxTitleChars)
            title := SubStr(title, 1, maxTitleChars - 3) "..."

        isSel := (i = StageCycleIdx)
        borderBg := isSel ? AccentBorderHex : "2B3142"
        titleFg := isSel ? AccentTextHex : "D8DEE9"

        borderCtrl := SwitcherGui.AddText("x" cx " y" cy " w" cardW " h" cardH " Background" borderBg)
        innerCtrl := SwitcherGui.AddText("x" (cx + 3) " y" (cy + 3) " w" (cardW - 6) " h" (cardH - 6) " Background1F2430")

        SwitcherGui.SetFont(titleFont " Bold c" titleFg, "Segoe UI")
        titleCtrl := SwitcherGui.AddText("x" (cx + pad) " y" (cy + 5) " w" thumbW " h" titleH " Background1F2430 +0x200", title)

        slotCtrl := SwitcherGui.AddText("x" (cx + pad) " y" (cy + titleH + 6) " w" thumbW " h" thumbH " Background11131A")

        clickFn := SelectAndCommitStageCard.Bind(i)
        for ctrl in [borderCtrl, innerCtrl, titleCtrl, slotCtrl] {
            ctrl.OnEvent("Click", clickFn)
            SwitcherCtrlToIdx[ctrl.Hwnd] := i
        }

        SwitcherCards.Push({
            hwnd: hwnd,
            border: borderCtrl,
            inner: innerCtrl,
            title: titleCtrl,
            slot: slotCtrl,
            titleFont: titleFont
        })
    }

    SwitcherGui.Show("w" guiW " h" guiH " NoActivate Hide")

    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", SwitcherGui.Hwnd, "ptr", rect)
    physW := NumGet(rect, 8, "int") - NumGet(rect, 0, "int")
    physH := NumGet(rect, 12, "int") - NumGet(rect, 4, "int")
    posX := target.x + Round((target.w - physW) / 2)
    posY := target.y + Round((target.h - physH) / 2)

    DllCall("SetWindowPos", "ptr", SwitcherGui.Hwnd, "ptr", -1
        , "int", posX, "int", posY, "int", 0, "int", 0
        , "uint", 0x0051) ; SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW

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

    slotRect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", slotHwnd, "ptr", slotRect)
    DllCall("MapWindowPoints", "ptr", 0, "ptr", destHwnd, "ptr", slotRect, "uint", 2)

    dstL := NumGet(slotRect, 0, "int")
    dstT := NumGet(slotRect, 4, "int")
    dstR := NumGet(slotRect, 8, "int")
    dstB := NumGet(slotRect, 12, "int")
    dstW := dstR - dstL
    dstH := dstB - dstT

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

    ; DWM_THUMBNAIL_PROPERTIES is 1-byte packed (45 bytes total)
    props := Buffer(45, 0)
    NumPut("uint", 0x1D, props, 0)
    NumPut("int", dstL, "int", dstT, "int", dstR, "int", dstB, props, 4)
    NumPut("uchar", 255, props, 36)
    NumPut("int", 1, props, 37)
    NumPut("int", 0, props, 41)

    DllCall("dwmapi\DwmUpdateThumbnailProperties", "ptr", hThumb, "ptr", props, "int")
}

UpdateStageSwitcherSelection() {
    global SwitcherCards, StageCycleIdx, StageHoverIdx, AccentTextHex, AccentBorderHex
    for i, card in SwitcherCards {
        isSel := (i = StageCycleIdx)
        isHover := (i = StageHoverIdx)

        ; Alt+Tab controls the selection ring; mouse hover independently highlights card surface/title
        borderBg := isSel ? AccentBorderHex : "2B3142"
        innerBg := isHover ? "2A3142" : "1F2430"
        titleFg := isHover ? "FFFFFF" : (isSel ? AccentTextHex : "D8DEE9")

        card.border.Opt("+Background" borderBg)
        card.inner.Opt("+Background" innerBg)
        card.title.Opt("+Background" innerBg)
        card.title.SetFont(card.titleFont " Bold c" titleFg, "Segoe UI")

        card.border.Redraw()
        card.inner.Redraw()
        card.title.Redraw()
        card.slot.Redraw()
    }
}

HideStageSwitcherHud() {
    global SwitcherGui, SwitcherCards, SwitcherThumbs, SwitcherCtrlToIdx, StageHoverIdx, SwitcherMouseMoved
    StageHoverIdx := 0
    SwitcherMouseMoved := false
    for hThumb in SwitcherThumbs {
        try DllCall("dwmapi\DwmUnregisterThumbnail", "ptr", hThumb)
    }
    SwitcherThumbs := []
    SwitcherCards := []
    SwitcherCtrlToIdx := Map()
    if IsObject(SwitcherGui) {
        try SwitcherGui.Destroy()
        SwitcherGui := ""
    }
}

; ============================================================================
; Unified Flash Card OSD (replaces all ToolTips)
; ============================================================================

ShowModeFlash(label, glyph, accentHex := "60A5FA", durationMs := 1000) {
    global FlashGui

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

    if IsObject(FlashGui) {
        try FlashGui.Destroy()
    }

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
    WinSetTransparent(235, FlashGui.Hwnd)

    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", FlashGui.Hwnd, "ptr", rect)
    guiW := NumGet(rect, 8, "int") - NumGet(rect, 0, "int")
    posX := target.x + Round((target.w - guiW) / 2)
    posY := target.y + 44

    DllCall("SetWindowPos", "ptr", FlashGui.Hwnd, "ptr", -1
        , "int", posX, "int", posY, "int", 0, "int", 0
        , "uint", 0x0051) ; SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW

    SetTimer(HideModeFlash, -durationMs)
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

WriteAutoStartShortcut(silent := false) {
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
    RebuildTrayMenu()
    if !silent
        ShowModeFlash("Auto-Start ON (" cur.mode ")", Chr(0xE73E), "4ADE80", 1200)
}

RemoveAutoStartShortcut(silent := false) {
    global STARTUP_LNK
    if FileExist(STARTUP_LNK)
        FileDelete(STARTUP_LNK)
    RebuildTrayMenu()
    if !silent
        ShowModeFlash("Auto-Start OFF", Chr(0xE711), "94A3B8", 1200)
}

InitAutoStart() {
    state := GetAutoStartState()
    if (state.status = "conflict") {
        SetTimer(() => OverwriteAutoStartPrompt(true), -400)
    }
}

OverwriteAutoStartPrompt(isStartupCheck := false) {
    state := GetAutoStartState()
    if (state.status != "conflict") {
        RebuildTrayMenu()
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
        RebuildTrayMenu()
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

    if (x < workL)
        x := workL
    if (x + TARGET_W > workR)
        x := workR - TARGET_W

    return { x: x, y: monT, w: TARGET_W, h: TARGET_H }
}

GetAutoStageRule(hwnd) {
    global AutoStageEnabled, AutoStageRules
    if (!AutoStageEnabled || AutoStageRules.Length = 0)
        return ""

    procName := ""
    try procName := WinGetProcessName(hwnd)
    if (procName = "")
        return ""

    for rule in AutoStageRules {
        if (StrLower(rule.proc) = StrLower(procName))
            return rule
    }
    return ""
}

MaybeAutoStageWindow(hwnd) {
    global AutoStagedHwnds, SavedWindows, PendingAutoStage

    if (AutoStagedHwnds.Has(hwnd) || SavedWindows.Has(hwnd) || PendingAutoStage.Has(hwnd))
        return false

    rule := GetAutoStageRule(hwnd)
    if !IsObject(rule)
        return false

    ; Some apps (e.g. Firefox/Zen Gecko windows) fire foreground before setting title or
    ; restoring session bounds. Retry briefly until the window is ready, then verify settle.
    if IsSwitchableAppWindow(hwnd) {
        ApplyStageToWindow(hwnd, rule.borderless, rule.borderless ? "Auto-Staged" : "Auto-Snapped")
        ScheduleAutoStageVerify(hwnd, rule.borderless, 600)
        return true
    }

    PendingAutoStage[hwnd] := { attempts: 1, borderless: rule.borderless }
    SetTimer(() => RetryPendingAutoStage(hwnd), -200)
    return false
}

RetryPendingAutoStage(hwnd) {
    global PendingAutoStage, AutoStagedHwnds, SavedWindows

    if !PendingAutoStage.Has(hwnd)
        return

    entry := PendingAutoStage[hwnd]
    if (!DllCall("IsWindow", "ptr", hwnd) || AutoStagedHwnds.Has(hwnd) || SavedWindows.Has(hwnd)) {
        PendingAutoStage.Delete(hwnd)
        return
    }

    if IsSwitchableAppWindow(hwnd) {
        PendingAutoStage.Delete(hwnd)
        ApplyStageToWindow(hwnd, entry.borderless, entry.borderless ? "Auto-Staged" : "Auto-Snapped")
        ScheduleAutoStageVerify(hwnd, entry.borderless, 600)
        return
    }

    if (entry.attempts >= 12) { ; ~2.4s max wait
        PendingAutoStage.Delete(hwnd)
        return
    }
    entry.attempts += 1
    SetTimer(() => RetryPendingAutoStage(hwnd), -200)
}

ScheduleAutoStageVerify(hwnd, borderless := true, delayMs := 600) {
    SetTimer(() => VerifyAutoStagedWindow(hwnd, borderless), -delayMs)
}

GetFrameCompensatedRect(hwnd, target) {
    ; For framed/custom-chrome windows (Borderless=OFF), compensate for Windows' invisible
    ; resize shadow border (DWMWA_EXTENDED_FRAME_BOUNDS) so visible edges sit flush like FancyZones.
    wr := Buffer(16, 0)
    ex := Buffer(16, 0)
    if (!DllCall("GetWindowRect", "ptr", hwnd, "ptr", wr)
        || DllCall("dwmapi\DwmGetWindowAttribute", "ptr", hwnd, "uint", 9, "ptr", ex, "uint", 16, "int") != 0) {
        return { x: target.x, y: target.y, w: target.w, h: target.h }
    }
    padL := Max(0, NumGet(ex, 0, "int") - NumGet(wr, 0, "int"))
    padT := Max(0, NumGet(ex, 4, "int") - NumGet(wr, 4, "int"))
    padR := Max(0, NumGet(wr, 8, "int") - NumGet(ex, 8, "int"))
    padB := Max(0, NumGet(wr, 12, "int") - NumGet(ex, 12, "int"))
    return {
        x: target.x - padL,
        y: target.y - padT,
        w: target.w + padL + padR,
        h: target.h + padT + padB
    }
}

VerifyAutoStagedWindow(hwnd, borderless := true) {
    global SavedWindows

    ; Only enforce if the window is still open and user didn't manually restore it via F13
    if (!SavedWindows.Has(hwnd) || !DllCall("IsWindow", "ptr", hwnd))
        return

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

    if borderless {
        rect := Buffer(16, 0)
        if !DllCall("GetWindowRect", "ptr", hwnd, "ptr", rect)
            return
        curX := NumGet(rect, 0, "int")
        curY := NumGet(rect, 4, "int")
        curW := NumGet(rect, 8, "int") - curX
        curH := NumGet(rect, 12, "int") - curY

        getLong := A_PtrSize = 8 ? "GetWindowLongPtr" : "GetWindowLong"
        setLong := A_PtrSize = 8 ? "SetWindowLongPtr" : "SetWindowLong"
        style := DllCall(getLong, "ptr", hwnd, "int", -16, "ptr")

        needsStyle := (style & 0x00CF0000) != 0
        needsPos := (curX != target.x || curY != target.y || curW != target.w || curH != target.h)

        if (needsStyle || needsPos) {
            if (WinGetMinMax(hwnd) = 1)
                WinRestore(hwnd)
            if needsStyle {
                exStyle := DllCall(getLong, "ptr", hwnd, "int", -20, "ptr")
                DllCall(setLong, "ptr", hwnd, "int", -16, "ptr", style & ~0x00CF0000, "ptr")
                DllCall(setLong, "ptr", hwnd, "int", -20, "ptr", exStyle & ~0x00020201, "ptr")
            }
            DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
                , "int", target.x, "int", target.y, "int", target.w, "int", target.h
                , "uint", 0x0064)
        }
    } else {
        ; Framed/custom-chrome snap-only check: compare visible DWM extended frame bounds
        ex := Buffer(16, 0)
        if (DllCall("dwmapi\DwmGetWindowAttribute", "ptr", hwnd, "uint", 9, "ptr", ex, "uint", 16, "int") != 0)
            return
        visX := NumGet(ex, 0, "int")
        visY := NumGet(ex, 4, "int")
        visW := NumGet(ex, 8, "int") - visX
        visH := NumGet(ex, 12, "int") - visY

        if (Abs(visX - target.x) > 2 || Abs(visY - target.y) > 2 || Abs(visW - target.w) > 2 || Abs(visH - target.h) > 2) {
            if (WinGetMinMax(hwnd) = 1)
                WinRestore(hwnd)
            comp := GetFrameCompensatedRect(hwnd, target)
            DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
                , "int", comp.x, "int", comp.y, "int", comp.w, "int", comp.h
                , "uint", 0x0064)
        }
    }
}

ToggleBorderless() {
    global SavedWindows

    hwnd := WinExist("A")
    if !hwnd
        return

    cls := WinGetClass(hwnd)
    if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
        return

    if SavedWindows.Has(hwnd) {
        RestoreBorderlessWindow(hwnd)
        return
    }

    ApplyStageToWindow(hwnd, true, "Main Stage ON")
}

RestoreBorderlessWindow(hwnd) {
    global SavedWindows

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    GWL_STYLE   := -16
    GWL_EXSTYLE := -20
    SWP_FLAGS   := 0x0064
    setLong := A_PtrSize = 8 ? "SetWindowLongPtr" : "SetWindowLong"

    state := SavedWindows.Delete(hwnd)
    if state.borderless {
        DllCall(setLong, "ptr", hwnd, "int", GWL_STYLE, "ptr", state.style, "ptr")
        DllCall(setLong, "ptr", hwnd, "int", GWL_EXSTYLE, "ptr", state.exStyle, "ptr")
    }
    DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
        , "int", state.x, "int", state.y, "int", state.w, "int", state.h
        , "uint", SWP_FLAGS)
    ShowModeFlash(state.borderless ? "Borderless OFF (Restored)" : "Main Stage Restored", Chr(0xE73F), "94A3B8", 1100)
}

ApplyStageToWindow(hwnd, stripBorders := true, labelPrefix := "Main Stage ON") {
    global SavedWindows, AutoStagedHwnds, GlobalOverride, LastFocusInStage, AccentTextHex

    DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    target := GetTargetRect()

    GWL_STYLE   := -16
    GWL_EXSTYLE := -20
    BORDER_MASK := 0x00CF0000
    EX_MASK     := 0x00020201
    SWP_FLAGS   := 0x0064

    getLong := A_PtrSize = 8 ? "GetWindowLongPtr" : "GetWindowLong"
    setLong := A_PtrSize = 8 ? "SetWindowLongPtr" : "SetWindowLong"

    if (WinGetMinMax(hwnd) = 1)
        WinRestore(hwnd)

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
        borderless: stripBorders,
        x: origX,
        y: origY,
        w: origW,
        h: origH
    }
    AutoStagedHwnds[hwnd] := true

    if stripBorders {
        newStyle   := style & ~BORDER_MASK
        newExStyle := exStyle & ~EX_MASK
        DllCall(setLong, "ptr", hwnd, "int", GWL_STYLE, "ptr", newStyle, "ptr")
        DllCall(setLong, "ptr", hwnd, "int", GWL_EXSTYLE, "ptr", newExStyle, "ptr")
        DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
            , "int", target.x, "int", target.y, "int", target.w, "int", target.h
            , "uint", SWP_FLAGS)
    } else {
        comp := GetFrameCompensatedRect(hwnd, target)
        DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0
            , "int", comp.x, "int", comp.y, "int", comp.w, "int", comp.h
            , "uint", SWP_FLAGS)
    }

    GlobalOverride := false
    LastFocusInStage := true
    ShowModeFlash(labelPrefix " (" target.w "x" target.h ")", Chr(0xE7F4), AccentTextHex, 1100)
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
