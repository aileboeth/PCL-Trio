# Runs one cargo command in horizon\ and watches the memory: stops only the processes it started when the
# PC runs short. Prints the peak of the biggest rustc. -Wait N: come back after N s with exit 8; run the
# same command again to go on waiting. Exit 9 = stopped for memory.
param([Parameter(Mandatory)][string]$Cargo, [string]$Exe = 'cargo', [string]$Tag = 'guard', [int]$Wait = 570, [string]$Source = 'horizon', [string]$Show = 'error|warning: unused|Finished|^test |panicked|left:|right:', [hashtable]$Env = @{})
$root = Split-Path $PSScriptRoot -Parent
$env:Path = "D:\Development\rust\cargo\bin;D:\Development\PortableGit\cmd;$env:Path"
$env:CARGO_INCREMENTAL = '0'; $env:CARGO_PROFILE_DEV_DEBUG = '0'; $env:CARGO_PROFILE_TEST_DEBUG = '0'
$env:HORIZON_TEST_RESOURCES = "$root\horizon\.local\horizon-client\26.3"
$env:HORIZON_NO_AUDIO = '1'; $env:HORIZON_TELEMETRY_URL = 'off'; $env:HORIZON_HOME = "$root\run\test-home"
foreach ($k in $Env.Keys) { Set-Item "env:$k" $Env[$k] }
Set-Location "$root\$Source"
$log = "$root\run\perf\$Tag.txt"; $pidFile = "$root\run\perf\$Tag.pid"
$p = if (Test-Path $pidFile) { Get-Process -Id (Get-Content $pidFile) -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'cargo*' } }
if (-not $p) {
    $p = Start-Process $Exe $Cargo -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $p.Id | Out-File $pidFile
}
$null = $p.Handle
function Get-Tree([int]$id) { foreach ($c in Get-CimInstance Win32_Process -Filter "ParentProcessId=$id") { Get-Tree $c.ProcessId; $c } }
$watch = [Diagnostics.Stopwatch]::StartNew(); $low = 99; $peak = 0
while (-not $p.WaitForExit(2000)) {
    $os = Get-CimInstance Win32_OperatingSystem; $free = $os.FreePhysicalMemory / 1MB; $low = [math]::Min($low, $free)
    $tree = @(Get-Tree $p.Id)
    foreach ($c in $tree) { $peak = [math]::Max($peak, $c.PrivatePageCount / 1GB) }
    if ($free -lt 0.9 -and $os.FreeVirtualMemory / 1MB -lt 2.5) {
        "memory low after {0:n0} s, biggest of mine {1:n1} GB: stopped" -f $watch.Elapsed.TotalSeconds, $peak
        Stop-Process -Id $p.Id -Force -Confirm:$false -ErrorAction SilentlyContinue
        $tree | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
        Remove-Item $pidFile; Get-Content "$log.err" -Tail 2; exit 9
    }
    if ($watch.Elapsed.TotalSeconds -gt $Wait) { "still running, lowest free {0:n1} GB, biggest {1:n1} GB" -f $low, $peak; Get-Content "$log.err" -Tail 1; exit 8 }
}
Remove-Item $pidFile
"exit {0} in {1:n0} s, lowest free {2:n1} GB, biggest process {3:n1} GB" -f $p.ExitCode, $watch.Elapsed.TotalSeconds, $low, $peak
Get-Content "$log.err", $log | Where-Object { $_ -match $Show } | Select-Object -First 70 | ForEach-Object { $_.Substring(0, [math]::Min(260, $_.Length)) }
"target {0} MB" -f [int]((Get-ChildItem target -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB)
exit $p.ExitCode