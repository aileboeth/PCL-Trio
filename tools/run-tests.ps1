# Runs several test scripts side by side and prints what matters of each.
param([Parameter(Mandatory)][string]$Names, [Parameter(Mandatory)][string]$OutDir, [int]$Timeout = 420, [switch]$Brief)
$list = $Names -split ','
$jobs = foreach ($n in $list) { Start-Process powershell "-NoProfile -ExecutionPolicy Bypass -Command `"[Console]::OutputEncoding=[Text.Encoding]::UTF8; & '$PSScriptRoot\$n.ps1' -OutDir '$OutDir'`"" -PassThru -WindowStyle Hidden -RedirectStandardOutput "$OutDir\$n.out" -RedirectStandardError "$OutDir\$n.err" }
foreach ($j in $jobs) { if (-not $j.WaitForExit($Timeout * 1000)) { "timeout $($j.Id)" } }
foreach ($n in $list) {
    $o = Get-Content "$OutDir\$n.out" -Encoding UTF8
    "======== $n  pass=$(@($o -match '^PASS').Count)"
    $o | Where-Object { $_ -match '^(FAIL|      \||CRASH|failed|folder)' -or (-not $Brief -and $_ -match '^PASS') } | ForEach-Object { $_.Substring(0, [math]::Min(230, $_.Length)) }
}