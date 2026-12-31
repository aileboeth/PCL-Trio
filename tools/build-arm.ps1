# Cross-builds the release engine for the CC9e (Cortex-A73) into deploy\arm64-bots. Takes longer than one
# call may: exit 8 = still running, run it again. The build output goes away once the engine is copied.
# -Units: pieces the biggest crate is optimized in; 1 = upstream's setting, needs over 9 GB of free memory.
# -Jobs: the engine's crates take 2-3 GB each, so 2 on this 16 GB PC, and 1 for the last one.
param([int]$Wait = 570, [int]$Jobs = 2, [int]$Units = 16)
$root = Split-Path $PSScriptRoot -Parent
$env:Path = "$root\tools\cargo-zigbuild;$env:Path"
$env:CARGO_ZIGBUILD_ZIG_PATH = 'D:\agent\Claude\tools\zig-0.17.1\zig.exe'
$env:CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUSTFLAGS = '-Zthreads=8 -Ctarget-cpu=cortex-a73'
& "$PSScriptRoot\cargo-guard.ps1" -Exe "$root\tools\cargo-zigbuild\cargo-zigbuild.exe" -Tag arm -Wait $Wait -Cargo "zigbuild --config profile.release.package.horizon-client.codegen-units=$Units --locked --release -j $Jobs --target aarch64-unknown-linux-gnu.2.36 --no-default-features --features trio-parallel-spawn -p horizon-game --bin horizon-client"
$code = $LASTEXITCODE; $built = "$root\horizon\target\aarch64-unknown-linux-gnu\release\horizon-client"
if ($code -ne 8 -and $code -ne 9 -and (Select-String -Path "$root\run\perf\arm.txt.err" -Pattern 'Finished .release' -Quiet) -and (Test-Path $built)) {
    New-Item -ItemType Directory -Force "$root\deploy\arm64-bots" | Out-Null
    Copy-Item $built "$root\deploy\arm64-bots\horizon-engine" -Force
    "copied: {0:n0} MB" -f ((Get-Item $built).Length / 1MB)
    Remove-Item "$root\horizon\target" -Recurse -Force -Confirm:$false; 'target removed'; exit 0
}
exit $code