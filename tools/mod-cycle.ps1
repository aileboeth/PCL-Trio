# Builds a WASM mod and, when that worked, runs its test.
param([Parameter(Mandatory)][string]$Mod, [Parameter(Mandatory)][string]$Test, [Parameter(Mandatory)][string]$OutDir)
$out = powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\build-mod.ps1" -Mod $Mod 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { $out | Where-Object { $_ -notmatch 'Compiling|^\s*\|?\s*$' } | Select-Object -Last 90; exit 1 }
$out | Where-Object { $_ -match '^warning|built in|trio.*hmod' }
powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\$Test" -OutDir $OutDir 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(PASS|FAIL|      \||failed|folder|log:|CRASH)' } | ForEach-Object { $_.Substring(0, [math]::Min(420, $_.Length)) }