# Packs the Rust edition for a release: the client, the resource preparer and what it needs, licences and source notes.
# No Minecraft files are inside: the launcher prepares them from the player's own copy (RustPackage.cs).
#   pack-rust.ps1 -Version 26.3-1      -> run\release\PCL-Trio-Rust-26.3-1.zip, and the three values for RustPackage.cs
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$horizon = Join-Path $root 'horizon'
$stage = Join-Path $root 'run\rust-package'
$release = Join-Path $root 'run\release'
$zip = Join-Path $release "PCL-Trio-Rust-$Version.zip"
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage, $release | Out-Null

Copy-Item "$root\bin\horizon-client.exe", "$root\bin\horizon-prepare.exe", "$root\bin\horizon-wasm-std.wasm" $stage
Copy-Item "$horizon\research-lock.json", "$horizon\LICENSE", "$horizon\THIRD_PARTY_NOTICES.md" $stage
Copy-Item "$horizon\LICENSES" $stage -Recurse
# The preparer looks for its own Java helpers by a key over their sources, so the sources go along (as in Horizon's releases).
$parity = 'mods\horizon\src\test\java\dev\horizonlab\parity'
New-Item -ItemType Directory -Force "$stage\$parity", "$stage\exporters" | Out-Null
Copy-Item "$horizon\$parity\*" "$stage\$parity" -Recurse
$bundle = @(Get-ChildItem "$horizon\.local\exporters" -Directory | Where-Object { Test-Path "$($_.FullName)\manifest.json" })
if ($bundle.Count -ne 1) { throw "expected one exporter bundle, found $($bundle.Count)" }
Copy-Item "$($bundle[0].FullName)\server", "$($bundle[0].FullName)\client", "$($bundle[0].FullName)\manifest.json" "$stage\exporters" -Recurse
$stray = Get-ChildItem "$stage\exporters" -Recurse -File | Where-Object { $_.Name -ne 'manifest.json' -and ($_.Extension -ne '.class' -or $_.FullName -notmatch '\\dev\\horizonlab\\parity\\') }
if ($stray) { throw "unexpected files in the exporter bundle: $($stray.Name -join ', ')" }

$git = 'D:\Development\PortableGit\cmd\git.exe'
$commit = & $git -C $horizon rev-parse HEAD
$notes = @"
PCL Trio - Rust edition $Version (Minecraft 26.3)

This is a modified version of Horizon (https://github.com/horizon-rust/horizon). It is not an official Horizon build:
please don't report problems with it there.

Licence: LGPL-3.0-or-later, see LICENSE and LICENSES. Third-party parts: THIRD_PARTY_NOTICES.md.
Source: Horizon at commit $commit
        plus patches/0001, 0002 and 0003 from https://github.com/aileboeth/PCL-Trio (tag rust-$Version)
"@
[IO.File]::WriteAllText("$stage\SOURCE.txt", $notes.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))

if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
"Version = $Version"
"Sha256  = $((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower())"
"Size    = $((Get-Item -LiteralPath $zip).Length)"
