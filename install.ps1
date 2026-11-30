<#
.SYNOPSIS
  czero-modernized installer for Windows.

.DESCRIPTION
  Installs the czero-modernized AMX Mod X plugins into Counter-Strike: Condition Zero.
  If Metamod or AMX Mod X is not installed, it downloads the official builds from
  amxmodx.org and checks their SHA-256. It writes a manifest of each change to
  czero\addons\czero-modernized\manifest.txt and backs up each file that it replaces.
  A second run first removes the first install.

.PARAMETER Game
  The Half-Life folder (default: found in the Steam libraries).
.PARAMETER NoText
  Do not change the menu text (gun names, buy menu prices).
.PARAMETER NoBinds
  Do not install the key binds (client config).
.PARAMETER Uninstall
  Remove czero-modernized and restore the backed-up files.
.PARAMETER Yes
  Do not ask questions.
#>
[CmdletBinding()]
param(
    [string]$Game = $env:CZ_GAME,
    [switch]$NoText,
    [switch]$NoBinds,
    [switch]$Uninstall,
    [switch]$Yes
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # the progress bar of Windows PowerShell 5.1 makes downloads very slow
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Version = 'dev'
if (Test-Path (Join-Path $Here 'VERSION')) { $Version = (Get-Content (Join-Path $Here 'VERSION') -TotalCount 1).Trim() }
$MarkBegin = '// >>> czero-modernized (do not edit this block)'
$MarkEnd = '// <<< czero-modernized'
$OffPrefix = ';czero-modernized-off;'
$Latin1 = [Text.Encoding]::GetEncoding(28591)

$AmxxUrl = 'https://www.amxmodx.org/amxxdrop/1.10'
$AmxxBase = 'amxmodx-1.10.0-git5490-base-windows.zip'
$AmxxBaseSha = 'ec0dfa9810a3320d09028c8a4c4a9b85234e571ae26d55020f4261871302c712'
$AmxxCs = 'amxmodx-1.10.0-git5490-cstrike-windows.zip'
$AmxxCsSha = '90b7a75813ec171dc153ea6c54ae9532cbf45ad347ff3063772f4eaa9a8ff3be'
$MetamodUrl = 'https://www.amxmodx.org/release/metamod-1.21.1-am.zip'
$MetamodSha = '1b441c97131f643fd7590bc568a8547ca3d7420ff4534e78a50d04e35fdf4a84'

function Say([string]$Text) { Write-Host $Text }
function Step([string]$Text) { Write-Host ''; Write-Host "== $Text" -ForegroundColor Yellow }
function Fail([string]$Text) { Write-Host "ERROR: $Text" -ForegroundColor Red; exit 1 }

# ---------------------------------------------------------------- game folder

function Get-SteamLibraries {
    $roots = @()
    foreach ($key in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        $item = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($item) {
            foreach ($name in 'SteamPath', 'InstallPath') {
                if ($item.PSObject.Properties[$name]) { $roots += ($item.$name -replace '/', '\') }
            }
        }
    }
    $roots += "${env:ProgramFiles(x86)}\Steam"
    $libraries = @()
    foreach ($root in ($roots | Select-Object -Unique)) {
        $libraries += $root
        $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            foreach ($line in Get-Content $vdf) {
                if ($line -match '^\s*"path"\s*"(.+)"\s*$') { $libraries += ($Matches[1] -replace '\\\\', '\') }
            }
        }
    }
    return $libraries | Select-Object -Unique
}

if (-not $Game) {
    foreach ($lib in Get-SteamLibraries) {
        $candidate = Join-Path $lib 'steamapps\common\Half-Life'
        if (Test-Path (Join-Path $candidate 'czero\liblist.gam')) { $Game = $candidate; break }
    }
    if (-not $Game) { Fail 'Condition Zero not found. Use -Game "<Half-Life folder>".' }
}
$Game = (Resolve-Path $Game).Path
$Cz = Join-Path $Game 'czero'
if (-not (Test-Path (Join-Path $Cz 'liblist.gam'))) { Fail "$Cz\liblist.gam not found: this is not the Half-Life folder with Condition Zero." }
$State = Join-Path $Cz 'addons\czero-modernized'
$Manifest = Join-Path $State 'manifest.txt'
Say "czero-modernized $Version"
Say "Game folder: $Game"
if (Get-Process -Name 'hl' -ErrorAction SilentlyContinue) { Say 'NOTE: the game is running. The changes apply at the next game start.' }

# ---------------------------------------------------------------- manifest helpers

function Get-Rel([string]$Path) { return $Path.Substring($Game.Length).TrimStart('\') }
function Add-Record([string]$Kind, [string]$Rel) { Add-Content -Path $Manifest -Value "$Kind`t$Rel" -Encoding UTF8 }
function Test-Record([string]$Kind, [string]$Rel) {
    if (-not (Test-Path $Manifest)) { return $false }
    return [bool](Get-Content $Manifest -Encoding UTF8 | Where-Object { $_ -eq "$Kind`t$Rel" })
}

# The lines of a text file, one pipeline item each (nothing for a missing or empty
# file). Use @(Read-Lines ...) where an array is necessary.
function Read-Lines([string]$Path) {
    if (-not (Test-Path $Path)) { return }
    $text = [IO.File]::ReadAllText($Path, $Latin1)
    if ($text.Length -eq 0) { return }
    $lines = $text -split "`r?`n"
    if ($lines.Count -gt 1 -and $lines[-1] -eq '') { $lines = $lines[0..($lines.Count - 2)] }
    $lines
}

# Write the lines with the line ends that the file has now (CRLF for a new file).
function Write-Lines([string]$Path, $Lines) {
    $newline = "`r`n"
    if (Test-Path $Path) {
        $old = [IO.File]::ReadAllText($Path, $Latin1)
        if (-not $old.Contains("`r`n") -and $old.Contains("`n")) { $newline = "`n" }
    }
    $joined = ''
    if ($Lines.Count -gt 0) { $joined = ($Lines -join $newline) + $newline }
    [IO.File]::WriteAllText($Path, $joined, $Latin1)
}

# Copy a file into the game. Back up a file that is there (once).
function Put-File([string]$Src, [string]$Dest) {
    $rel = Get-Rel $Dest
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Dest) | Out-Null
    if (Test-Path $Dest) {
        if (-not (Test-Record 'backup' $rel) -and -not (Test-Record 'file' $rel)) {
            $backup = Join-Path $State "backup\$rel"
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
            Copy-Item -LiteralPath $Dest -Destination $backup -Force
            Add-Record 'backup' $rel
        }
    } elseif (-not (Test-Record 'file' $rel)) {
        Add-Record 'file' $rel
    }
    Copy-Item -LiteralPath $Src -Destination $Dest -Force
}

# Back up a file once before an edit in place (or record it as new).
function Initialize-Edit([string]$Path) {
    $rel = Get-Rel $Path
    if ((Test-Record 'backup' $rel) -or (Test-Record 'file' $rel)) { return }
    if (Test-Path $Path) {
        $backup = Join-Path $State "backup\$rel"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
        Copy-Item -LiteralPath $Path -Destination $backup -Force
        Add-Record 'backup' $rel
    } else {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
        New-Item -ItemType File -Force -Path $Path | Out-Null
        Add-Record 'file' $rel
    }
}

function Remove-Block([string]$Path, [string]$Begin, [string]$End) {
    if (-not (Test-Path $Path)) { return }
    $out = New-Object System.Collections.Generic.List[string]
    $skip = $false
    foreach ($line in (Read-Lines $Path)) {
        if ($line -eq $Begin) { $skip = $true; continue }
        if ($line -eq $End) { $skip = $false; continue }
        if (-not $skip) { $out.Add($line) }
    }
    Write-Lines $Path $out
}

# Add a block of lines at the end of a text file, between markers. The uninstall
# removes only the block, so later edits of the user in the file stay.
function Add-Block([string]$Path, [string]$Begin, [string]$End, [string[]]$Body) {
    $rel = Get-Rel $Path
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
        New-Item -ItemType File -Force -Path $Path | Out-Null
        Add-Record 'blockfile' $rel
    }
    Remove-Block $Path $Begin $End
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($line in (Read-Lines $Path)) { $lines.Add($line) }
    $lines.Add($Begin)
    foreach ($line in $Body) { $lines.Add($line) }
    $lines.Add($End)
    Write-Lines $Path $lines
    if (-not (Test-Record 'block' $rel)) { Add-Record 'block' $rel }
}

# ---------------------------------------------------------------- uninstall

function Invoke-Uninstall {
    if (-not (Test-Path $Manifest)) { Say "Nothing to remove: no manifest at $Manifest"; return }
    Step 'Removing the earlier install'
    $records = @(Get-Content $Manifest -Encoding UTF8)
    [array]::Reverse($records)
    foreach ($record in $records) {
        if (-not $record -or -not $record.Contains("`t")) { continue }
        $kind, $rel = $record -split "`t", 2
        $path = Join-Path $Game $rel
        switch ($kind) {
            'file' { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
            'backup' {
                $backup = Join-Path $State "backup\$rel"
                if (Test-Path $backup) { Copy-Item -LiteralPath $backup -Destination $path -Force }
            }
            'block' { Remove-Block $path $MarkBegin $MarkEnd; Remove-Block $path ($MarkBegin -replace '^//', ';') ($MarkEnd -replace '^//', ';') }
            'unmark' {
                if (Test-Path $path) {
                    $lines = Read-Lines $path | ForEach-Object { if ($_.StartsWith($OffPrefix)) { $_.Substring($OffPrefix.Length) } else { $_ } }
                    Write-Lines $path @($lines)
                }
            }
            'blockfile' {
                if ((Test-Path $path) -and -not ((Read-Lines $path) -match '\S')) { Remove-Item -LiteralPath $path -Force }
            }
        }
    }
    Remove-Item -LiteralPath $State -Recurse -Force
    Say 'Removed. AMX Mod X and Metamod stay installed (other plugins can use them).'
}

if ($Uninstall) { Invoke-Uninstall; exit 0 }

$Dist = Join-Path $Here 'dist'
if (-not (Test-Path (Join-Path $Dist 'plugins'))) { Fail 'dist\plugins not found. Use a release archive.' }
if (-not $Yes) {
    $answer = Read-Host 'Install czero-modernized into this folder? [y/N]'
    if ($answer -notmatch '^(y|yes)$') { Say 'Stopped.'; exit 1 }
}

Invoke-Uninstall | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $State 'backup') | Out-Null
New-Item -ItemType File -Force -Path $Manifest | Out-Null
$Tmp = Join-Path ([IO.Path]::GetTempPath()) ("czm-" + [Guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

function Get-Checked([string]$Url, [string]$Out, [string]$Sha) {
    Invoke-WebRequest -Uri $Url -OutFile $Out -UseBasicParsing
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Out).Hash.ToLowerInvariant()
    if ($hash -ne $Sha) { Fail "bad SHA-256 of $Url" }
}

try {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    Step 'Metamod'
    $mmDll = Join-Path $Cz 'addons\metamod\dlls\metamod.dll'
    $mmIni = Join-Path $Cz 'addons\metamod\plugins.ini'
    if (Test-Path $mmDll) {
        Say 'Metamod is already installed.'
    } else {
        Say 'Downloading Metamod 1.21.1-am (amxmodx.org)...'
        Get-Checked $MetamodUrl (Join-Path $Tmp 'metamod.zip') $MetamodSha
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mmDll) | Out-Null
        $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $Tmp 'metamod.zip'))
        try {
            $entry = $zip.Entries | Where-Object { $_.FullName -eq 'addons/metamod/dlls/metamod.dll' }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $mmDll, $true)
        } finally { $zip.Dispose() }
        Say 'Metamod installed in czero\addons\metamod (it stays after an uninstall).'
    }

    Step 'AMX Mod X'
    if (Test-Path (Join-Path $Cz 'addons\amxmodx\dlls\amxmodx_mm.dll')) {
        Say 'AMX Mod X is already installed.'
    } else {
        Say 'Downloading AMX Mod X 1.10 (amxmodx.org)...'
        foreach ($pair in @(@($AmxxBase, $AmxxBaseSha), @($AmxxCs, $AmxxCsSha))) {
            $zipPath = Join-Path $Tmp $pair[0]
            Get-Checked "$AmxxUrl/$($pair[0])" $zipPath $pair[1]
            $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
            try {
                foreach ($entry in $zip.Entries) {
                    $dest = Join-Path $Cz ($entry.FullName -replace '/', '\')
                    if ($entry.FullName.EndsWith('/')) { New-Item -ItemType Directory -Force -Path $dest | Out-Null; continue }
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
                }
            } finally { $zip.Dispose() }
        }
        Say 'AMX Mod X installed in czero\addons\amxmodx (it stays after an uninstall).'
    }
    # Metamod loads AMX Mod X. This line stays after an uninstall, as AMX Mod X does.
    $mmLines = @(Read-Lines $mmIni)
    if (-not ($mmLines -match 'amxmodx_mm\.dll')) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mmIni) | Out-Null
        Write-Lines $mmIni (@($mmLines) + 'win32 addons\amxmodx\dlls\amxmodx_mm.dll')
    }

    Step 'Plugins'
    $amxx = Join-Path $Cz 'addons\amxmodx'
    $listFile = Join-Path $Dist 'windows\plugins-czero-modernized.ini'
    $names = @(Read-Lines $listFile | ForEach-Object { if ($_ -match '^;?([a-z0-9_]+)\.amxx$') { $Matches[1] } })
    foreach ($name in $names) { Put-File (Join-Path $Dist "plugins\$name.amxx") (Join-Path $amxx "plugins\$name.amxx") }
    Put-File $listFile (Join-Path $amxx 'configs\plugins-czero-modernized.ini')
    Put-File (Join-Path $Dist 'windows\czero-modernized.cfg') (Join-Path $amxx 'configs\czero-modernized.cfg')
    Add-Block (Join-Path $amxx 'configs\amxx.cfg') $MarkBegin $MarkEnd @('exec addons/amxmodx/configs/czero-modernized.cfg')
    # A plugin of ours that plugins.ini also loads would run two times: turn the old line off.
    $pluginsIni = Join-Path $amxx 'configs\plugins.ini'
    $active = @(Read-Lines $listFile | ForEach-Object { if ($_ -match '^([a-z0-9_]+)\.amxx$') { $Matches[1] } })
    if (Test-Path $pluginsIni) {
        $changed = $false
        $lines = @(Read-Lines $pluginsIni | ForEach-Object {
            $line = $_
            foreach ($name in $active) {
                if ($line -match "^\s*$name\.amxx(\s|$)") { $line = $OffPrefix + $line; $changed = $true; Write-Host "plugins.ini: $name.amxx is now loaded from plugins-czero-modernized.ini" }
            }
            $line
        })
        if ($changed) { Write-Lines $pluginsIni $lines; Add-Record 'unmark' (Get-Rel $pluginsIni) }
    }
    Say "$($names.Count) plugins copied; the list is in addons\amxmodx\configs\plugins-czero-modernized.ini"

    $addon = Join-Path $Game 'czero_addon'
    if (-not $NoText) {
        Step 'Menu text (buy menu prices, gun names)'
        foreach ($row in Get-Content (Join-Path $Here 'game\buy_prices.tsv')) {
            if ($row -match '^\s*(#|$)') { continue }
            $file, $command, $cost = $row -split "`t"
            $dest = Join-Path $addon "resource\UI\$file"
            $rel = Get-Rel $dest
            if (-not (Test-Record 'file' $rel) -and -not (Test-Record 'backup' $rel)) {
                $src = Join-Path $Game "cstrike\resource\UI\$file"
                if (-not (Test-Path $src)) { Say "skipped $file (no stock file)"; continue }
                Put-File $src $dest
            }
            $want = $false
            $lines = @(Read-Lines $dest | ForEach-Object {
                $line = $_
                $fields = ($line.Trim() -split '\s+')
                if ($fields.Count -ge 2 -and $fields[0] -eq '"command"' -and $fields[1] -eq "`"$command`"") { $want = $true }
                elseif ($want -and $fields[0] -eq '"cost"') { $line = $line -replace '"[0-9]*"\s*$', "`"$cost`""; $want = $false }
                elseif ($fields[0] -eq '}') { $want = $false }
                $line
            })
            Write-Lines $dest $lines
        }
        # Find a real Python 3. The Microsoft Store stub "python.exe" exists also with no Python.
        $python = $null
        foreach ($cmd in @(@('py', '-3'), @('python3'), @('python'))) {
            if (-not (Get-Command $cmd[0] -ErrorAction SilentlyContinue)) { continue }
            $probeArgs = @($cmd | Select-Object -Skip 1) + @('-c', 'import sys; print(sys.version_info[0] * 100 + sys.version_info[1])')
            $probe = & $cmd[0] @probeArgs 2>$null
            if ($LASTEXITCODE -eq 0 -and [int]("0$probe".Trim()) -ge 308) { $python = $cmd; break }
        }
        # The tool runs on copies in a temporary folder. Only a good result goes into the
        # game: an empty or missing text file in czero_addon would remove all game text.
        $names = Join-Path $Tmp 'names'
        $loc = Join-Path $Cz 'resource\czero_english.txt'
        $titles = Join-Path $Cz 'titles.txt'
        if (-not $python) {
            Say 'Python 3 not found: the gun names and price labels stay as in CZ (the buy menu buttons still use the CS2 prices).'
        } elseif (-not (Test-Path $loc) -or -not (Test-Path $titles)) {
            Say 'czero\resource\czero_english.txt or czero\titles.txt not found: the gun names stay as in CZ.'
        } else {
            New-Item -ItemType Directory -Force -Path (Join-Path $names 'czero\resource') | Out-Null
            Copy-Item -LiteralPath $loc -Destination (Join-Path $names 'czero\resource\czero_english.txt')
            Copy-Item -LiteralPath $titles -Destination (Join-Path $names 'czero\titles.txt')
            $pyArgs = @($python | Select-Object -Skip 1) + @('-I', (Join-Path $Here 'tools\gen_weapon_names.py'), $names)
            & $python[0] @pyArgs 2>$null | Out-Null
            $outLoc = Join-Path $names 'czero_addon\resource\czero_english.txt'
            $outTitles = Join-Path $names 'czero_addon\titles.txt'
            if ($LASTEXITCODE -eq 0 -and (Test-Path $outLoc) -and (Test-Path $outTitles) -and
                (Get-Item $outLoc).Length -gt 0 -and (Get-Item $outTitles).Length -gt 0) {
                Put-File $outLoc (Join-Path $addon 'resource\czero_english.txt')
                Put-File $outTitles (Join-Path $addon 'titles.txt')
                Say "Gun names: 'CV-47 (AK-47)' and CS2 price labels in czero_addon."
            } else {
                Say 'The gun name tool failed: the gun names and price labels stay as in CZ.'
            }
        }
    }

    Step 'Client config'
    $clientCfg = Join-Path $Cz 'czero-modernized-client.cfg'
    Put-File (Join-Path $Dist 'windows\czero-modernized-client.cfg') $clientCfg
    if ($NoBinds) { Write-Lines $clientCfg @(Read-Lines $clientCfg | Where-Object { $_ -notmatch '^bind ' }) }
    Add-Block (Join-Path $Cz 'userconfig.cfg') $MarkBegin $MarkEnd @('exec czero-modernized-client.cfg')

    Set-Content -Path (Join-Path $State 'version.txt') -Value $Version
    Add-Record 'file' (Get-Rel (Join-Path $State 'version.txt'))
} finally {
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Step 'Done'
Say "czero-modernized $Version is installed."
Say ''
Say 'Set these Steam launch options for Condition Zero'
Say '(Library > Condition Zero > Properties > Launch Options):'
Say ''
Say '    -dll addons\metamod\dlls\metamod.dll -addons -insecure'
Say ''
Say '  -dll ...    loads Metamod (AMX Mod X runs in it)'
Say '  -addons     loads czero_addon (the menu text)'
Say '  -insecure   turns VAC off for your own server'
Say ''
Say 'ONLINE PLAY: remove these options before you join a VAC server.'
Say ''
Say 'Remove the mod:  install.ps1 -Uninstall  (or install.bat -Uninstall)'
