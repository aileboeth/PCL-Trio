# Builds the client for this PC (it is the dedicated server too, with --dedicated) into bin\. Takes longer
# than one call may: exit 8 = still running, run it again. The engine it replaces stays as
# bin\horizon-client.old.exe; the build output goes away.
# -Units: more parts of the biggest crate need less memory at once (16 needs over 9 GB); compare the speed afterwards.
param([int]$Wait = 570, [int]$Jobs = 3, [int]$Units = 64)
$root = Split-Path $PSScriptRoot -Parent
& "$PSScriptRoot\cargo-guard.ps1" -Tag client -Wait $Wait -Show '^error|error\[|Finished' -Cargo "build --locked --profile fast -j $Jobs --config profile.fast.package.horizon-client.codegen-units=$Units --features trio-parallel-spawn -p horizon-game --bin horizon-client"
$code = $LASTEXITCODE; $built = "$root\horizon\target\fast\horizon-client.exe"
if ($code -ne 8 -and $code -ne 9 -and (Select-String -Path "$root\run\perf\client.txt.err" -Pattern 'Finished .fast' -Quiet) -and (Test-Path $built)) {
    if (Test-Path "$root\bin\horizon-client.exe") { Move-Item "$root\bin\horizon-client.exe" "$root\bin\horizon-client.old.exe" -Force }
    Copy-Item $built "$root\bin\horizon-client.exe"
    "copied: {0:n0} MB" -f ((Get-Item $built).Length / 1MB)
    Remove-Item "$root\horizon\target" -Recurse -Force -Confirm:$false; 'target removed'; exit 0
}
exit $code