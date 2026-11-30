# Installer test (Windows): a fake game folder with small synthetic stock files.
# It runs install.ps1, a second install, and -Uninstall, and checks the result.
# The first install downloads Metamod and AMX Mod X from amxmodx.org.
# Usage: powershell -File tests\installer_test.ps1   (dist\ must exist)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$W = Join-Path ([IO.Path]::GetTempPath()) ("czm-test-" + [Guid]::NewGuid())
$G = Join-Path $W 'Half-Life'
$script:Fails = 0
function Check([string]$Name, [scriptblock]$Test) {
    if (& $Test) { Write-Host "PASS: $Name" } else { Write-Host "FAIL: $Name"; $script:Fails++ }
}
function Write-Text([string]$Path, [string]$Text) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    [IO.File]::WriteAllText($Path, $Text, [Text.Encoding]::GetEncoding(28591))
}
function Get-Snapshot {
    Get-ChildItem -Recurse -File $G | Where-Object { $_.FullName -notmatch '\\addons\\(amxmodx|metamod)\\' } |
        Sort-Object FullName | ForEach-Object { "$($_.FullName.Substring($G.Length)) $((Get-FileHash $_.FullName).Hash)" }
}

try {
    Write-Text "$G\czero\liblist.gam" "game `"Condition Zero`"`r`ngamedll `"dlls\mp.dll`"`r`n"
    Write-Text "$G\czero\userconfig.cfg" "// my settings`r`nfps_max 144`r`n"
    $res = "`"x`"`r`n{`r`n`t`"A`"`r`n`t{`r`n`t`t`"command`"`t`t`"ak47`"`r`n`t`t`"cost`"`t`t`t`"2500`"`r`n`t}`r`n`t`"B`"`r`n`t{`r`n`t`t`"command`"`t`t`"glock`"`r`n`t`t`"cost`"`t`t`t`"400`"`r`n`t}`r`n}`r`n"
    foreach ($f in 'BuyEquipment_CT', 'BuyEquipment_TER', 'BuyPistols_CT', 'BuyPistols_TER', 'BuyRifles_CT', 'BuyRifles_TER') {
        Write-Text "$G\cstrike\resource\UI\$f.res" $res
    }
    New-Item -ItemType Directory -Force -Path "$G\czero\resource" | Out-Null
    [IO.File]::WriteAllText("$G\czero\resource\czero_english.txt", "`"lang`"`r`n{`r`n`"Tokens`"`r`n{`r`n`"Cstrike_AK47`"`t`"CV-47`"`r`n`"CStrike_AK47Price`"`t`": `$2500`"`r`n}`r`n}`r`n", [Text.Encoding]::Unicode)
    Write-Text "$G\czero\titles.txt" "AK_TITLE`r`n{`r`nCV-47`r`n}`r`n"
    $before = Get-Snapshot

    & "$Root\install.ps1" -Game $G -Yes | Out-Null
    $A = "$G\czero\addons\amxmodx"
    Check 'AMX Mod X downloaded' { Test-Path "$A\dlls\amxmodx_mm.dll" }
    Check 'Metamod downloaded' { Test-Path "$G\czero\addons\metamod\dlls\metamod.dll" }
    Check 'plugins copied' { (Get-ChildItem "$A\plugins\cs2_*.amxx").Count -ge 5 }
    Check 'Linux-only plugins not copied' { -not (Test-Path "$A\plugins\silent_reload.amxx") }
    Check 'amxx.cfg runs our config' { (Get-Content "$A\configs\amxx.cfg") -contains 'exec addons/amxmodx/configs/czero-modernized.cfg' }
    Check 'Metamod loads AMX Mod X' { (Get-Content "$G\czero\addons\metamod\plugins.ini") -match 'amxmodx_mm\.dll' }
    Check 'buy menu: AK-47 cost 2700' { (Get-Content "$G\czero_addon\resource\UI\BuyRifles_TER.res" -Raw) -match '"ak47"\s+"cost"\s+"2700"' }
    Check 'buy menu: glock cost 200' { (Get-Content "$G\czero_addon\resource\UI\BuyPistols_CT.res" -Raw) -match '"glock"\s+"cost"\s+"200"' }
    Check 'userconfig.cfg runs the client config, user lines stay' {
        $lines = Get-Content "$G\czero\userconfig.cfg"; ($lines -contains 'exec czero-modernized-client.cfg') -and ($lines -contains 'fps_max 144')
    }
    Check 'no Linux binds in the client config' { -not ((Get-Content "$G\czero\czero-modernized-client.cfg") -match 'xhair_builder') }

    & "$Root\install.ps1" -Game $G -Yes | Out-Null
    Check 'second install: one block only' { @((Get-Content "$G\czero\userconfig.cfg") -eq 'exec czero-modernized-client.cfg').Count -eq 1 }

    Add-Content -Path "$A\configs\plugins.ini" -Value 'csgo_grenades.amxx debug'
    $pluginsBefore = @(Get-Content "$A\configs\plugins.ini")
    & "$Root\install.ps1" -Game $G -Yes | Out-Null
    Check 'old plugin line turned off' { (Get-Content "$A\configs\plugins.ini") -contains ';czero-modernized-off;csgo_grenades.amxx debug' }

    & "$Root\install.ps1" -Game $G -Uninstall | Out-Null
    Check 'uninstall: plugins.ini restored' { -not (Compare-Object $pluginsBefore @(Get-Content "$A\configs\plugins.ini") -SyncWindow 0) }
    Check 'uninstall: game files as before' { -not (Compare-Object $before (Get-Snapshot)) }
    Check 'uninstall: AMX Mod X stays loaded' { (Get-Content "$G\czero\addons\metamod\plugins.ini") -match 'amxmodx_mm\.dll' }
} finally {
    Remove-Item -LiteralPath $W -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:Fails -eq 0) { Write-Host 'TEST PASSED' } else { Write-Host "TEST FAILED ($($script:Fails))"; exit 1 }
