# Runs build-client.ps1 or build-arm.ps1 with as many jobs as the memory allows: three for the small crates,
# one for horizon-client (up to 9 GB), then five for the rest. Exit 8 = still running, run it again.
param([Parameter(Mandatory)][ValidateSet('client', 'arm')][string]$What, [int]$Wait = 560)
$root = Split-Path $PSScriptRoot -Parent
$log = "$root\run\perf\$What.txt.err"; $pidFile = "$root\run\perf\$What.pid"
$end = (Get-Date).AddSeconds($Wait)
function Get-Tree([int]$id) { foreach ($c in Get-CimInstance Win32_Process -Filter "ParentProcessId=$id") { Get-Tree $c.ProcessId; $c } }
function Get-Last { if (Test-Path $log) { (Get-Content $log | Where-Object { $_ -match 'Compiling (horizon\S*)' } | Select-Object -Last 1) -replace '.*Compiling (\S+).*', '$1' } }
while ($true) {
    $state = "$root\run\perf\$What.stage"; $jobs = if (Test-Path $state) { [int](Get-Content $state) } else { 3 }
    $left = [int]($end - (Get-Date)).TotalSeconds; if ($left -lt 15) { exit 8 }
    $slice = [math]::Min($left, 45)
    $out = & "$PSScriptRoot\build-$What.ps1" -Jobs $jobs -Wait $slice; $code = $LASTEXITCODE
    if ($code -eq 8) {
        $last = Get-Last; $next = $jobs
        if ($jobs -eq 3 -and $last -match '^horizon-(client|mod-host|mod-wasm)$') { $next = 1 }
        if ($jobs -eq 1 -and $last -match '^horizon-(mod-render|mod-wasm|game|client-gameplay|chunk-native)$' -and (Get-Content $log | Select-String 'Compiling horizon-client v' -Quiet)) { $next = 5 }
        if ($next -ne $jobs) {
            "after $last`: $jobs -> $next jobs"
            $id = [int](Get-Content $pidFile); $tree = @(Get-Tree $id)
            Stop-Process -Id $id -Force -Confirm:$false; $tree | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
            Remove-Item $pidFile; $next | Out-File $state
        }
        continue
    }
    if ($code -eq 9) { "memory low with $jobs jobs"; if ($jobs -eq 1) { $out; exit 9 }; 1 | Out-File $state; continue }
    $out; Remove-Item $state -ErrorAction SilentlyContinue; exit $code
}