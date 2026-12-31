# Builds the headless development engine for this PC into bin\dev, without debug info, and removes the
# build output again (the 5 GB rule). -Keep leaves target\ for quick rebuilds while working on it.
param([switch]$Keep)
$root = Split-Path $PSScriptRoot -Parent
$env:Path = "D:\Development\rust\cargo\bin;D:\Development\PortableGit\cmd;$env:Path"
$env:CARGO_INCREMENTAL = '0'; $env:CARGO_PROFILE_DEV_DEBUG = '0'
Set-Location "$root\horizon"
$watch = [Diagnostics.Stopwatch]::StartNew()
cmd /c "cargo build --locked -j 12 --no-default-features --features trio-parallel-spawn -p horizon-game --bin horizon-client --message-format short 2>&1" | Where-Object { $_ -match 'error|warning|Finished' } | Select-Object -First 60
$code = $LASTEXITCODE
if ($code -eq 0) { New-Item -ItemType Directory -Force "$root\bin\dev" | Out-Null; Copy-Item 'target\debug\horizon-client.exe' "$root\bin\dev" -Force }
$size = [int]((Get-ChildItem target -Recurse -Force -File | Measure-Object Length -Sum).Sum / 1MB)
"exit $code in $([int]$watch.Elapsed.TotalSeconds) s, target $size MB"
if (-not $Keep -or $size -gt 5000) { Remove-Item target -Recurse -Force -Confirm:$false; 'target removed' }
exit $code