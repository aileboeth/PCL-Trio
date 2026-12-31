# Builds the release version of PCL Trio into app\PCL Trio.exe: one file with its own .NET runtime, nothing to install.
# Close PCL Trio before running this. The data folder app\PCLTrio is not touched.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'launcher'
$out = Join-Path $root 'run\launcher-publish'
$app = Join-Path $root 'app'
$exe = Join-Path $app 'PCL Trio.exe'
if (Get-Process | Where-Object { $_.Path -eq $exe }) { 'PCL Trio is running: close it first'; exit 3 }
$env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'
$env:PATH = "$env:DOTNET_ROOT;$env:PATH"
$env:DOTNET_CLI_HOME = Join-Path $env:DOTNET_ROOT '.home'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'; $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
if (-not $env:HTTPS_PROXY) { $env:HTTPS_PROXY = 'http://127.0.0.1:7890' }
# As in upstream's scripts\publish-launcher.ps1; no keys are set, so none are compiled in.
$env:PCL_WRITE_SECRET = '1'; $env:UseSharedCompilation = 'false'; $env:MSBUILDDISABLENODEREUSE = '1'
$watch = [Diagnostics.Stopwatch]::StartNew()
& "$env:DOTNET_ROOT\dotnet.exe" publish "$source\Plain Craft Launcher 2\Plain Craft Launcher 2.csproj" '-p:Configuration=Release' '-p:Platform=x64' `
    '-p:EnableCompressionInSingleFile=true' '-p:DeleteExistingFiles=true' -o $out --self-contained --nologo -v q '-clp:ErrorsOnly'
if ($LASTEXITCODE -ne 0) { "publish failed: $LASTEXITCODE"; exit 1 }
& "$source\scripts\pack-legacy-ui.ps1" -PublishDir $out
New-Item -ItemType Directory -Force $app | Out-Null
Copy-Item -LiteralPath "$out\Plain Craft Launcher 2.exe" -Destination $exe -Force
'{0}  {1:N0} MB  {2:N0} s' -f $exe, ((Get-Item -LiteralPath $exe).Length / 1MB), $watch.Elapsed.TotalSeconds
