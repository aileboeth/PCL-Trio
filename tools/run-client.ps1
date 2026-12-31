# Starts the self-built Horizon 26.3 client with its own data folder (pcl-trio\run\home).
# It reads nothing from PCL2 and writes nothing there. Extra arguments go to the game, e.g.
#   .\run-client.ps1 --world Test --creative --render-distance 12
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root 'run'
# bin\ holds a copy of the build, so target\ can be cleaned; fall back to the build itself.
$exe = Join-Path $root 'bin\horizon-client.exe'
if (-not (Test-Path $exe)) { $exe = Join-Path $root 'horizon\target\fast\horizon-client.exe' }

$env:HORIZON_HOME = Join-Path $run 'home'
$env:HORIZON_LAUNCHER_HOME = Join-Path $run 'launcher'
$env:HORIZON_LAUNCHER_LOCATION_FILE = Join-Path $run 'launcher-location.json'
$env:HORIZON_LAUNCHER_NO_SELF_UPDATE = '1'
$env:HORIZON_TELEMETRY_URL = 'off'
$env:HORIZON_NO_DISCORD = '1'
$env:HORIZON_SESSION_FILE = ''
New-Item -ItemType Directory -Force $env:HORIZON_HOME, $env:HORIZON_LAUNCHER_HOME | Out-Null

$resources = Join-Path $root 'horizon\.local\horizon-client\26.3'
# No account: single player only, no outside connections.
& $exe --developer-single-player --resources $resources --game-dir $env:HORIZON_HOME @args
exit $LASTEXITCODE
