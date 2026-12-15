[CmdletBinding()]
param(
    [ValidateSet("Check", "Sync")]
    [string]$Action = "Check",

    [int]$TargetW = 3440,
    [int]$TargetH = 1440,

    [ValidateSet("monitor", "workarea")]
    [string]$CenterMode = "monitor",

    [string]$ProfileName = "G9 Main Stage (AHK Managed)",
    [string]$ProfileUuid = "{706F6532-2159-4148-8B00-000000003440}",
    [string]$OutFile = ""
)

$ErrorActionPreference = "Stop"

function Write-Report([string]$text) {
    if ($OutFile) {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($OutFile, $text, $utf8NoBom)
    } else {
        Write-Output $text
    }
}

function Fail-Report([string]$msg) {
    Write-Report "ERROR: $msg"
    exit 1
}

# Ensure Per-Monitor V2 DPI awareness so screen bounds and working area are in physical pixels
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class FzDpiHelper {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
"@
[FzDpiHelper]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
Add-Type -AssemblyName System.Windows.Forms

$primary = [System.Windows.Forms.Screen]::PrimaryScreen
$bounds = $primary.Bounds
$work = $primary.WorkingArea

$screenW = $bounds.Width
$screenH = $bounds.Height
$workL = $work.X
$workT = $work.Y
$workW = $work.Width
$workH = $work.Height
$workR = $workL + $workW

$dpi = [FzDpiHelper]::GetDpiForSystem()
$dpiPct = [math]::Round($dpi / 96.0 * 100)

# Detect docked taskbar edge and size from Bounds vs WorkingArea
$tbLeft = $work.X - $bounds.X
$tbRight = ($bounds.X + $bounds.Width) - ($work.X + $work.Width)
$tbTop = $work.Y - $bounds.Y
$tbBottom = ($bounds.Y + $bounds.Height) - ($work.Y + $work.Height)

$tbParts = @()
if ($tbLeft -gt 0)   { $tbParts += "Left (${tbLeft}px)" }
if ($tbRight -gt 0)  { $tbParts += "Right (${tbRight}px)" }
if ($tbTop -gt 0)    { $tbParts += "Top (${tbTop}px)" }
if ($tbBottom -gt 0) { $tbParts += "Bottom (${tbBottom}px)" }
$taskbarDesc = if ($tbParts.Count -gt 0) { $tbParts -join ", " } else { "None / Auto-hide" }

if ($TargetW -gt $workW) {
    Fail-Report "Stage width (${TargetW}px) exceeds Primary Monitor WorkingArea width (${workW}px). Choose a smaller Stage preset in Settings."
}

# Compute target window X/Y according to CenterMode
if ($CenterMode -eq "workarea") {
    $TargetX = $workL + [int][math]::Round(($workW - $TargetW) / 2.0)
} else {
    $TargetX = $bounds.X + [int][math]::Round(($screenW - $TargetW) / 2.0)
}
$TargetY = if ($TargetH -lt $workH) { $workT + [int][math]::Round(($workH - $TargetH) / 2.0) } else { $workT }

# Clamp inside WorkingArea horizontally if taskbar is unusually wide
if ($TargetX -lt $workL) { $TargetX = $workL }
if (($TargetX + $TargetW) -gt $workR) { $TargetX = $workR - $TargetW }

$fzDir = Join-Path $env:LocalAppData "Microsoft\PowerToys\FancyZones"
$customPath = Join-Path $fzDir "custom-layouts.json"
$appliedPath = Join-Path $fzDir "applied-layouts.json"
$vdPath = Join-Path $fzDir "last-used-virtual-desktop.json"
$editorPath = Join-Path $fzDir "editor-parameters.json"

if (-not (Test-Path $fzDir)) {
    Fail-Report "PowerToys FancyZones directory not found at: $fzDir`r`nInstall and enable PowerToys FancyZones first."
}

function Read-JsonFile([string]$path) {
    if (-not (Test-Path $path)) { return $null }
    $raw = Get-Content -Path $path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    return ($raw | ConvertFrom-Json)
}

function Write-JsonNoBom([string]$path, $obj) {
    $json = $obj | ConvertTo-Json -Depth 10
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $json, $utf8NoBom)
}

# PowerToys FancyZones divides WorkingArea (excluding docked taskbar), not full Bounds
$leftPx = $TargetX - $workL
$centerPx = $TargetW
$rightPx = $workR - ($TargetX + $TargetW)

if ($leftPx -le 0 -or $rightPx -le 0 -or $centerPx -le 0) {
    Fail-Report "Stage width (${TargetW}px) leaves no space for Left/Right zones inside WorkingArea (${workW}px).`r`nChoose a smaller Stage preset in Settings (e.g. 2560x1440 for a 34`" 3440x1440 monitor)."
}

$expLeftPct = [int][math]::Round($leftPx / $workW * 10000.0)
$expRightPct = [int][math]::Round($rightPx / $workW * 10000.0)
$expCenterPct = 10000 - $expLeftPct - $expRightPct

if ($expLeftPct -le 0 -or $expRightPct -le 0 -or $expCenterPct -le 0) {
    Fail-Report "Computed FancyZones grid percentages [$expLeftPct, $expCenterPct, $expRightPct] are invalid for a 3-column layout.`r`nChoose a smaller Stage preset in Settings."
}

$expLeftActualPx = [int][math]::Round($workW * $expLeftPct / 10000.0)
$expCenterActualPx = [int][math]::Round($workW * $expCenterPct / 10000.0)
$expRightActualPx = [int][math]::Round($workW * $expRightPct / 10000.0)

# Determine active virtual desktop and primary monitor identifier
$vdObj = Read-JsonFile $vdPath
$activeVd = if ($vdObj) { $vdObj.'last-used-virtual-desktop' } else { $null }

$editorObj = Read-JsonFile $editorPath
$primaryMonitorId = $null
$primaryMonitorInstance = $null
if ($editorObj -and $editorObj.monitors) {
    $monitors = @($editorObj.monitors | Where-Object { $null -ne $_ })
    # Match actual Windows Primary Monitor (origin 0,0), NOT 'is-selected' (last clicked in editor)
    $prim = $monitors | Where-Object { $_.'left-coordinate' -eq 0 -and $_.'top-coordinate' -eq 0 } | Select-Object -First 1
    if (-not $prim) {
        $prim = $monitors | Where-Object { $_.'monitor-number' -eq 1 } | Select-Object -First 1
    }
    if (-not $prim) {
        $prim = $monitors | Select-Object -First 1
    }
    if ($prim) {
        $primaryMonitorId = $prim.monitor
        $primaryMonitorInstance = $prim.'monitor-instance-id'
    }
}

$appliedObj = Read-JsonFile $appliedPath
$customObj = Read-JsonFile $customPath

if (-not $appliedObj) {
    Fail-Report "Missing applied-layouts.json in $fzDir.`r`nOpen PowerToys FancyZones Editor once so PowerToys initializes its monitor configuration."
}

# Fresh PowerToys installs may not have custom-layouts.json yet
if (-not $customObj) {
    $customObj = [PSCustomObject]@{ 'custom-layouts' = @() }
}

function Find-ActiveAppliedEntry($appliedList) {
    $valid = @($appliedList | Where-Object { $null -ne $_ })
    if ($primaryMonitorId -and $primaryMonitorInstance -and $activeVd) {
        $m = $valid | Where-Object {
            $_.device.monitor -eq $primaryMonitorId -and $_.device.'monitor-instance' -eq $primaryMonitorInstance -and $_.device.'virtual-desktop' -eq $activeVd
        } | Select-Object -First 1
        if ($m) { return $m }
    }
    if ($primaryMonitorId -and $activeVd) {
        $m = $valid | Where-Object {
            $_.device.monitor -eq $primaryMonitorId -and $_.device.'virtual-desktop' -eq $activeVd
        } | Select-Object -First 1
        if ($m) { return $m }
    }
    if ($activeVd) {
        $m = $valid | Where-Object {
            $_.device.'monitor-number' -eq 1 -and $_.device.'virtual-desktop' -eq $activeVd
        } | Select-Object -First 1
        if ($m) { return $m }
    }
    if ($primaryMonitorId) {
        $m = $valid | Where-Object { $_.device.monitor -eq $primaryMonitorId } | Select-Object -First 1
        if ($m) { return $m }
    }
    return ($valid | Select-Object -First 1)
}

if ($Action -eq "Sync") {
    foreach ($p in @($customPath, $appliedPath)) {
        if (Test-Path $p) {
            $bak = "$p.bak"
            if (-not (Test-Path $bak)) {
                Copy-Item -Path $p -Destination $bak -Force
            }
        }
    }

    $managedLayout = [ordered]@{
        uuid = $ProfileUuid
        name = $ProfileName
        type = "grid"
        info = [ordered]@{
            rows = 1
            columns = 3
            'rows-percentage' = @(10000)
            'columns-percentage' = @($expLeftPct, $expCenterPct, $expRightPct)
            'cell-child-map' = @(,@(0, 1, 2))
            'show-spacing' = $false
            spacing = 0
            'sensitivity-radius' = 20
        }
    }

    # Filter out $null so PowerShell 5.1 never injects null into an empty custom-layouts array
    $newCustomList = New-Object System.Collections.ArrayList
    $replaced = $false
    foreach ($layout in @($customObj.'custom-layouts' | Where-Object { $null -ne $_ })) {
        if ($layout.uuid -ieq $ProfileUuid) {
            [void]$newCustomList.Add($managedLayout)
            $replaced = $true
        } else {
            [void]$newCustomList.Add($layout)
        }
    }
    if (-not $replaced) {
        [void]$newCustomList.Add($managedLayout)
    }

    $outCustom = [ordered]@{ 'custom-layouts' = @($newCustomList.ToArray()) }
    Write-JsonNoBom $customPath $outCustom

    $activeEntry = Find-ActiveAppliedEntry @($appliedObj.'applied-layouts')
    if (-not $activeEntry) {
        Fail-Report "Could not find an active primary monitor entry in applied-layouts.json."
    }

    $activeEntry.'applied-layout'.uuid = $ProfileUuid
    $activeEntry.'applied-layout'.type = "custom"
    $activeEntry.'applied-layout'.'show-spacing' = $false
    $activeEntry.'applied-layout'.spacing = 0
    $activeEntry.'applied-layout'.'zone-count' = 3

    Write-JsonNoBom $appliedPath $appliedObj

    $appliedObj = Read-JsonFile $appliedPath
    $customObj = Read-JsonFile $customPath
}

# --- Build Check / Status Report ---
$activeEntry = Find-ActiveAppliedEntry @($appliedObj.'applied-layouts')
$activeUuid = if ($activeEntry) { $activeEntry.'applied-layout'.uuid } else { "(none)" }
$activeType = if ($activeEntry) { $activeEntry.'applied-layout'.type } else { "(none)" }
$activeShowSpacing = if ($activeEntry) { [bool]$activeEntry.'applied-layout'.'show-spacing' } else { $false }
$activeSpacing = if ($activeEntry) { [int]$activeEntry.'applied-layout'.spacing } else { 0 }
$activeMonitorLabel = if ($activeEntry) { $activeEntry.device.monitor } else { "(unknown)" }

$matchedCustom = @($customObj.'custom-layouts' | Where-Object { $null -ne $_ }) | Where-Object { $_.uuid -ieq $activeUuid } | Select-Object -First 1
$activeName = if ($matchedCustom) { $matchedCustom.name } else { "Built-in ($activeType)" }
$isManaged = ($activeUuid -ieq $ProfileUuid)

$issues = New-Object System.Collections.ArrayList
$currentColsLine = "N/A (not a 3-column custom grid)"
$currentPxLine = "N/A"
$deltaLine = ""

if (($tbTop -gt 0 -or $tbBottom -gt 0) -and $workH -lt $TargetH) {
    [void]$issues.Add("Horizontal taskbar detected ($taskbarDesc) -> WorkArea height is ${workH}px (< ${TargetH}px). Move taskbar to Left/Right or enable auto-hide for full ${TargetH}px height.")
}

if (-not $matchedCustom) {
    [void]$issues.Add("Active layout is not a custom layout (currently: $activeName).")
} elseif ($matchedCustom.type -ne "grid") {
    [void]$issues.Add("Active custom layout '$activeName' is type '$($matchedCustom.type)', expected 3-column 'grid'.")
} else {
    $cols = @($matchedCustom.info.'columns-percentage')
    $layoutShowSpacing = [bool]$matchedCustom.info.'show-spacing'
    if ($cols.Count -ne 3) {
        [void]$issues.Add("Expected 3 columns (Left | Stage | Right), found $($cols.Count).")
    } else {
        $cLeftPx = [int][math]::Round($workW * $cols[0] / 10000.0)
        $cCenterPx = [int][math]::Round($workW * $cols[1] / 10000.0)
        $cRightPx = [int][math]::Round($workW * $cols[2] / 10000.0)

        $currentColsLine = "$($cols[0]) | $($cols[1]) | $($cols[2])  (sum=$($cols[0]+$cols[1]+$cols[2]))"
        $currentPxLine = "$cLeftPx | $cCenterPx | $cRightPx px"

        $dLeft = $cLeftPx - $leftPx
        $dCenter = $cCenterPx - $centerPx
        $dRight = $cRightPx - $rightPx

        if ([math]::Abs($dLeft) -gt 1 -or [math]::Abs($dCenter) -gt 1 -or [math]::Abs($dRight) -gt 1) {
            $signC = if ($dCenter -ge 0) { "+$dCenter" } else { "$dCenter" }
            $barHint = if ($dCenter -gt 0) { " (~$([math]::Round($dCenter / 2.0, 1)) px black bar per side)" } else { " (narrower than stage width)" }
            [void]$issues.Add("Zone mismatch vs WorkingArea (${workW}px): Left ${cLeftPx}px (want ${leftPx}px), Center ${cCenterPx}px (want ${centerPx}px, $signC px$barHint), Right ${cRightPx}px (want ${rightPx}px).")
            $deltaLine = "Delta vs target: Left $($dLeft)px | Center $($signC)px | Right $($dRight)px"
        }
    }

    if ($activeShowSpacing -or $layoutShowSpacing) {
        [void]$issues.Add("Zone spacing is ON (spacing=${activeSpacing}px) -> causes gaps/misalignment; must be OFF.")
    }
}

$status = if ($issues.Count -eq 0) {
    if ($isManaged) { "OK (AHK-MANAGED PROFILE ACTIVE)" } else { "OK (DIMENSIONS MATCH TARGET)" }
} else {
    "MISMATCH (NEEDS SYNC OR ADJUSTMENT)"
}

$streamW = [int][math]::Round($TargetW * 1080.0 / $TargetH)
$arNine = [math]::Round($TargetW / $TargetH * 9.0, 1)
$arLabel = if ([math]::Abs($arNine - [math]::Round($arNine)) -lt 0.05) { "$([int][math]::Round($arNine)):9" } else { "${arNine}:9" }

$lines = @(
    "=== G9 Main Stage ($arLabel) FancyZones Status ==="
    "Result:          $status"
    ""
    "Monitor:         $activeMonitorLabel (${screenW}x${screenH} physical, ${dpiPct}% DPI)"
    "Working Area:    ${workW}x${workH} @ X=${workL}, Y=${workT}"
    "Taskbar:         $taskbarDesc"
    "Center Mode:     $CenterMode"
    "Stage Target:    ${TargetW}x${TargetH} @ X=${TargetX}, Y=${TargetY}  ($arLabel -> ${streamW}x1080 stream)"
    "Target Zones:    ${expLeftActualPx} | ${expCenterActualPx} | ${expRightActualPx} px  (within WorkingArea)"
    "Target Grid %:   ${expLeftPct} | ${expCenterPct} | ${expRightPct}  (show-spacing: false)"
    ""
    "Active Layout:   $activeName"
    "Active UUID:     $activeUuid"
    "Active Grid %:   $currentColsLine"
    "Active Zones:    $currentPxLine"
    "Show Spacing:    $activeShowSpacing (spacing=${activeSpacing}px)"
)

if ($deltaLine) {
    $lines += $deltaLine
}

if ($Action -eq "Sync") {
    $lines += ""
    $lines += "Action:          Synced '$ProfileName' and applied it to $activeMonitorLabel."
    $lines += "Note:            PowerToys FancyZones reloads automatically; if zones don't update"
    $lines += "                 immediately, restart PowerToys from the system tray."
}

if ($issues.Count -gt 0) {
    $lines += ""
    $lines += "Issues found:"
    foreach ($iss in $issues) {
        $lines += "  - $iss"
    }
    $lines += ""
    $lines += "Fix: Click 'Sync AHK-Managed Profile' (or set columns-percentage to"
    $lines += "     [$expLeftPct, $expCenterPct, $expRightPct] and show-spacing=false)."
}

Write-Report ($lines -join "`r`n")
