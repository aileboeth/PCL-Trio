# Builds a WASM mod (.hmod, runs on any CPU) and, when missing, the shared WASM standard library
# that has to sit beside the engine. The first run installs the Rust version the repository pins.
param([Parameter(Mandatory)][string]$Mod)
$root = Split-Path $PSScriptRoot -Parent
$env:Path = "$root\bin;D:\Development\rust\cargo\bin;D:\Development\PortableGit\cmd;$env:Path"
$env:CARGO_INCREMENTAL = '0'
$env:CARGO_BUILD_JOBS = '6'
Remove-Item Env:\CARGO_TARGET_DIR -ErrorAction SilentlyContinue
[Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'
Set-Location (Join-Path $root "mods\$Mod")
$watch = [Diagnostics.Stopwatch]::StartNew()
cargo-horizon-mod horizon-mod build --wasm
if ($LASTEXITCODE -ne 0) { "mod build failed: $LASTEXITCODE"; exit 1 }
$std = Join-Path $root 'deploy\horizon-wasm-std.wasm'
if (-not (Test-Path $std)) {
    cargo-horizon-mod horizon-mod wasm-std $std
    if ($LASTEXITCODE -ne 0) { "wasm std build failed: $LASTEXITCODE"; exit 1 }
}
"built in $([int]$watch.Elapsed.TotalSeconds) s"
Get-ChildItem 'target\horizon-mod\*.hmod', $std | Select-Object FullName, Length | Format-Table -AutoSize -Wrap
