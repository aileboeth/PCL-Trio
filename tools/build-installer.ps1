# Makes the two files of a launcher release from app\PCL Trio.exe (run build-launcher.ps1 first):
#   run\release\PCL-Trio-<version>-x64.exe    the launcher alone; the automatic update takes the .exe with "x64" in its name
#   run\release\PCL-Trio-Setup-<version>.exe  the installer; its name must NOT contain x64
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$exe = Join-Path $root 'app\PCL Trio.exe'
$release = Join-Path $root 'run\release'
$version = ([IO.File]::ReadAllText("$root\launcher\Plain Craft Launcher 2\metadata.json") | ConvertFrom-Json).version.base
$built = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion
if ($built -ne "$version.0") { throw "app\PCL Trio.exe is $built, but metadata.json says $version" }
$nsis = @("$env:LOCALAPPDATA\tauri\NSIS\makensis.exe", 'C:\Program Files (x86)\NSIS\makensis.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $nsis) { throw 'NSIS was not found' }
New-Item -ItemType Directory -Force $release | Out-Null
Copy-Item -LiteralPath $exe "$release\PCL-Trio-$version-x64.exe" -Force
$setup = "$release\PCL-Trio-Setup-$version.exe"
& $nsis /V2 /INPUTCHARSET UTF8 "/DVERSION=$version" "/DEXE=$exe" "/DOUT=$setup" "/DICON=$root\launcher\Plain Craft Launcher 2\Images\icon.ico" "$PSScriptRoot\installer.nsi"
if ($LASTEXITCODE -ne 0) { throw "makensis failed: $LASTEXITCODE" }
Get-ChildItem $release -Filter "PCL-Trio-*$version*" | ForEach-Object { '{0}  {1:N1} MB' -f $_.FullName, ($_.Length / 1MB) }
