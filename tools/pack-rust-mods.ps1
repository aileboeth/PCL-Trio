# Packs a Rust edition that GitHub built with native mods (.github/workflows/rust-mods.yml) for a release.
#   pack-rust-mods.ps1 -Build 26.4.1-1 -Run 53015403236     downloads that run's result
#     -> run\release\PCL-Trio-Rust-26.4.1-1.zip, and the entry for launcher\Plain Craft Launcher 2\rust-versions.json
# No Minecraft files are inside: the launcher prepares them from the player's own copy (RustPackage.cs).
param([Parameter(Mandatory)][string]$Build, [Parameter(Mandatory)][string]$Run)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$gh = "$env:LOCALAPPDATA\Programs\GitHub CLI\bin\gh.exe"
$from = Join-Path $root "run\ci-$Run"
if (-not (Test-Path $from)) { & $gh run download $Run -R aileboeth/PCL-Trio -D $from; if ($LASTEXITCODE) { throw 'download failed' } }
$game = @(Get-ChildItem $from -Recurse -Directory -Filter 'native-*' | Where-Object { Test-Path "$($_.FullName)\native-mods.json" })
if ($game.Count -ne 1) { throw "expected one build, found $($game.Count)" }
$game = $game[0].FullName
$made = Get-Content "$game\native-mods.json" -Raw -Encoding UTF8 | ConvertFrom-Json
if (@($made.left_out).Count) { throw "mods were left out: $($made.left_out.id -join ', ')" }
$lock = Get-Content "$game\research-lock.json" -Raw -Encoding UTF8 | ConvertFrom-Json

$stage = Join-Path $root 'run\rust-package'; $release = Join-Path $root 'run\release'; $zip = Join-Path $release "PCL-Trio-Rust-$Build.zip"
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage, $release | Out-Null
# Left out: Horizon's own test tools, its server and remote control, and the official launcher's marks.
robocopy $game $stage /E /XD "$game\tools" /XF horizon-ctl.exe horizon-server.exe PLAY.txt .installed .last-used .horizon-game-architecture.json /NFL /NDL /NJH /NJS /NP | Out-Null
if (Get-ChildItem $stage -Recurse -Filter '*.jar') { throw 'a jar is in the package' }
$list = ($made.mods | ForEach-Object { "        $($_.id) $($_.version)" }) -join "`n"
$notes = @"
PCL Trio - Rust edition $Build (Minecraft $($lock.minecraft.version))

This is Horizon (https://github.com/horizon-rust/horizon) with native mods compiled in. It is not an official Horizon
build: please don't report problems with it there.

Licence: Horizon is LGPL-3.0-or-later, see LICENSE and LICENSES. Every mod keeps its own licence, see its folder in horizon-native-mods.
Jade (mod_jade_port.dll, by Snownee, port by ItsTheLemon) is CC BY-NC-SA 4.0: not for commercial use. To pass this
        package on commercially, leave that mod out.
Source: Horizon at commit $($made.horizon) (official build $($made.base))
        the complete source and licence of each mod: horizon-native-mods
        how it was built: .github/workflows/rust-mods.yml in https://github.com/aileboeth/PCL-Trio (tag rust-$Build)
Changed by PCL Trio: tweakeroo_port, tweakermore and minihud show the original mods' Chinese texts
        (mods-zh and tools/mods_zh.py in the repository above)
Mods:
$list
"@
[IO.File]::WriteAllText("$stage\SOURCE.txt", $notes.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
@"
    {
      "id": "$($lock.minecraft.version)",
      "build": "$Build",
      "sha256": "$((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower())",
      "size": $((Get-Item -LiteralPath $zip).Length),
      "manifest": "$($lock.minecraft.manifest_sha1)",
      "java": $($lock.minecraft.java_major),
"@
