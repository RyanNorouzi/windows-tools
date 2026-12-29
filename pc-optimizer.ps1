<#
PC optimizer: safe, reversible gaming tweaks. No downloads, no security changes.

  .\pc-optimizer.ps1          Report only. Changes nothing.
  .\pc-optimizer.ps1 -Apply   Apply the tweaks. Saves the old settings first.
  .\pc-optimizer.ps1 -Undo    Put the old settings back.

What -Apply does:
  - Switches to the High performance power plan, keeping your current
    screen-off and sleep times.
  - Turns Game Mode on.
  - Turns off Xbox Game Bar background recording (uses GPU in every game).
  - Deletes temp files older than 2 days from your user Temp folder
    (files in use are skipped).
It only reports startup apps, disk space and memory use. It never disables
anything on its own.
#>
param([switch]$Apply, [switch]$Undo)

$backupFile = Join-Path $PSScriptRoot 'pc-optimizer-backup.json'
$HighPerfGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'

$regTweaks = @(
    @{ Name = 'Game Mode';                     Path = 'HKCU:\Software\Microsoft\GameBar';                          Value = 'AutoGameModeEnabled'; Want = 1 }
    @{ Name = 'Background game recording';     Path = 'HKCU:\System\GameConfigStore';                              Value = 'GameDVR_Enabled';     Want = 0 }
    @{ Name = 'Game Bar capture';              Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR';   Value = 'AppCaptureEnabled';   Want = 0 }
)

function Get-RegValue($path, $name) {
    try { (Get-ItemProperty -Path $path -Name $name -ErrorAction Stop).$name } catch { $null }
}

function Get-ActiveScheme {
    $line = powercfg /getactivescheme
    if ($line -match '([0-9a-fA-F-]{36})\s+\((.+)\)') {
        [pscustomobject]@{ Guid = $Matches[1]; Name = $Matches[2] }
    }
}

function Find-HighPerfScheme {
    # If a fast plan is already active, keep it.
    $active = Get-ActiveScheme
    if ($active.Guid -eq $HighPerfGuid -or $active.Name -match 'High performance|Ultimate Performance') { return $active }
    foreach ($line in (powercfg /list)) {
        if ($line -match '([0-9a-fA-F-]{36})\s+\((.+)\)') {
            if ($Matches[1] -eq $HighPerfGuid -or $Matches[2] -match 'High performance|Ultimate Performance') {
                return [pscustomobject]@{ Guid = $Matches[1]; Name = $Matches[2] }
            }
        }
    }
    $null
}

function Get-PowerIndex($scheme, $sub, $setting) {
    $out = powercfg /query $scheme $sub $setting
    $ac = ($out | Select-String 'Current AC Power Setting Index: (0x[0-9a-fA-F]+)').Matches.Groups[1].Value
    $dc = ($out | Select-String 'Current DC Power Setting Index: (0x[0-9a-fA-F]+)').Matches.Groups[1].Value
    [pscustomobject]@{ AC = [Convert]::ToInt32($ac, 16); DC = [Convert]::ToInt32($dc, 16) }
}

function Get-OldTempFiles {
    $cutoff = (Get-Date).AddDays(-2)
    Get-ChildItem -Path $env:TEMP -Recurse -Force -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cutoff -and $_.FullName -notmatch '\\Temp\\claude\\' }
}

function Show-Report {
    Write-Host "`n=== PC optimizer report ===" -ForegroundColor Cyan

    $scheme = Get-ActiveScheme
    $hp = Find-HighPerfScheme
    $planOk = $hp -and $scheme.Guid -eq $hp.Guid
    Write-Host ("Power plan:                 {0}  {1}" -f $scheme.Name, $(if ($planOk) { '[OK]' } else { '[can switch to High performance]' }))

    foreach ($t in $regTweaks) {
        $cur = Get-RegValue $t.Path $t.Value
        $shown = if ($null -eq $cur) { 'not set (Windows default)' } else { $cur }
        $ok = $cur -eq $t.Want -or ($null -eq $cur -and $t.Value -eq 'AutoGameModeEnabled')
        $want = if ($t.Want -eq 1) { 'on' } else { 'off' }
        Write-Host ("{0,-27} {1}  {2}" -f "$($t.Name):", $shown, $(if ($ok) { '[OK]' } else { "[can turn $want]" }))
    }

    $temp = @(Get-OldTempFiles)
    $mb = [math]::Round((($temp | Measure-Object Length -Sum).Sum) / 1MB)
    Write-Host ("Old temp files:             {0} files, {1} MB  {2}" -f $temp.Count, $mb, $(if ($mb -gt 50) { '[can clean]' } else { '[OK]' }))

    $c = Get-PSDrive C
    $freeGB = [math]::Round($c.Free / 1GB)
    $totalGB = [math]::Round(($c.Free + $c.Used) / 1GB)
    Write-Host ("Disk C: free:               {0} GB of {1} GB  {2}" -f $freeGB, $totalGB, $(if ($freeGB -lt 50) { '[LOW - uninstall unused games/apps]' } else { '[OK]' }))

    $os = Get-CimInstance Win32_OperatingSystem
    $usedPct = [math]::Round(100 - ($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100))
    Write-Host ("Memory in use:              {0}%" -f $usedPct)

    Write-Host "`nBiggest memory users:" -ForegroundColor Cyan
    Get-Process | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ App = $_.Name; MB = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) }
    } | Sort-Object MB -Descending | Select-Object -First 8 | Format-Table -AutoSize | Out-String | Write-Host

    Write-Host "Apps that start with Windows (turn off unneeded ones in Task Manager > Startup apps):" -ForegroundColor Cyan
    $runKeys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    foreach ($k in $runKeys) {
        $props = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
        if ($props) { $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { Write-Host "  - $($_.Name)" } }
    }
    foreach ($dir in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
        Get-ChildItem $dir -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  - $($_.BaseName)" }
    }
    Write-Host ""
}

if ($Undo) {
    if (-not (Test-Path $backupFile)) { Write-Host "No backup found, nothing to undo."; exit 1 }
    $b = Get-Content $backupFile -Raw | ConvertFrom-Json
    powercfg /setactive $b.PowerScheme | Out-Null
    Write-Host "Power plan restored."
    foreach ($r in $b.Registry) {
        if ($null -eq $r.Old) { Remove-ItemProperty -Path $r.Path -Name $r.Value -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $r.Path -Name $r.Value -Value $r.Old -Type DWord }
        Write-Host "Restored $($r.Value)."
    }
    Remove-Item $backupFile
    Write-Host "Undo done. (Deleted temp files can't be brought back, but they were only temp files.)"
    exit 0
}

if (-not $Apply) {
    Show-Report
    Write-Host "Report only - nothing was changed. Run with -Apply to make the changes, -Undo to reverse them." -ForegroundColor Yellow
    exit 0
}

# ---- Apply ----
$scheme = Get-ActiveScheme
if (-not (Test-Path $backupFile)) {
    $backup = [ordered]@{
        PowerScheme = $scheme.Guid
        Registry    = @($regTweaks | ForEach-Object { @{ Path = $_.Path; Value = $_.Value; Old = (Get-RegValue $_.Path $_.Value) } })
    }
    $backup | ConvertTo-Json -Depth 4 | Set-Content $backupFile
    Write-Host "Saved old settings to $backupFile"
}

$hp = Find-HighPerfScheme
if (-not $hp) {
    $dup = powercfg -duplicatescheme $HighPerfGuid
    if ($dup -match '([0-9a-fA-F-]{36})') { $hp = [pscustomobject]@{ Guid = $Matches[1]; Name = 'High performance' } }
}
if ($hp -and $hp.Guid -ne $scheme.Guid) {
    # Carry over the current screen-off and sleep times so they don't change.
    $video = Get-PowerIndex $scheme.Guid SUB_VIDEO VIDEOIDLE
    $sleep = Get-PowerIndex $scheme.Guid SUB_SLEEP STANDBYIDLE
    powercfg /setacvalueindex $hp.Guid SUB_VIDEO VIDEOIDLE $video.AC
    powercfg /setdcvalueindex $hp.Guid SUB_VIDEO VIDEOIDLE $video.DC
    powercfg /setacvalueindex $hp.Guid SUB_SLEEP STANDBYIDLE $sleep.AC
    powercfg /setdcvalueindex $hp.Guid SUB_SLEEP STANDBYIDLE $sleep.DC
    powercfg /setactive $hp.Guid
    Write-Host "Power plan: switched to $($hp.Name) (screen-off and sleep times kept)."
} elseif ($hp) {
    Write-Host "Power plan: already $($hp.Name), kept."
} else {
    Write-Host "Power plan: High performance plan not available, skipped."
}

foreach ($t in $regTweaks) {
    if (-not (Test-Path $t.Path)) { New-Item -Path $t.Path -Force | Out-Null }
    Set-ItemProperty -Path $t.Path -Name $t.Value -Value $t.Want -Type DWord
    Write-Host "$($t.Name): set."
}

$temp = @(Get-OldTempFiles)
$freed = 0
foreach ($f in $temp) {
    try { $len = $f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $len } catch { }
}
Write-Host ("Temp files: freed {0} MB." -f [math]::Round($freed / 1MB))

Write-Host "`nDone. Restart games for the changes to take effect. Run with -Undo to reverse." -ForegroundColor Green
