# Draws PCL Trio's own icon (three overlapping circles = Java, Bedrock, Rust) and writes icon.png + icon.ico into both launcher projects.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path $PSScriptRoot -Parent
function New-Icon([int]$size) {
    $bitmap = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.ScaleTransform($size / 256, $size / 256)
    # Small sizes fill the whole square, or the circles get too small to read.
    $edge = if ($size -le 32) { 0 } else { 12 }
    $side = 256 - 2 * $edge; $d = 112
    $tile = New-Object Drawing.Drawing2D.GraphicsPath
    $tile.AddArc($edge, $edge, $d, $d, 180, 90); $tile.AddArc($edge + $side - $d, $edge, $d, $d, 270, 90)
    $tile.AddArc($edge + $side - $d, $edge + $side - $d, $d, $d, 0, 90); $tile.AddArc($edge, $edge + $side - $d, $d, $d, 90, 90); $tile.CloseFigure()
    $fill = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 256, 256), ([Drawing.Color]::FromArgb(255, 45, 106, 240)), ([Drawing.Color]::FromArgb(255, 18, 46, 140))
    $g.FillPath($fill, $tile)
    $r = if ($size -le 32) { 58 } else { 50 }
    $colors = [Drawing.Color]::FromArgb(235, 255, 255, 255), [Drawing.Color]::FromArgb(215, 130, 220, 255), [Drawing.Color]::FromArgb(215, 178, 190, 255)
    $centers = @(128, 88), @(88, 157), @(168, 157)
    foreach ($i in 1, 2, 0) {
        $brush = New-Object Drawing.SolidBrush $colors[$i]
        $g.FillEllipse($brush, $centers[$i][0] - $r, $centers[$i][1] - $r, 2 * $r, 2 * $r); $brush.Dispose()
    }
    $g.Dispose(); $bitmap
}
function Get-Png([int]$size) { $b = New-Icon $size; $m = New-Object IO.MemoryStream; $b.Save($m, [Drawing.Imaging.ImageFormat]::Png); $b.Dispose(); , $m.ToArray() }
$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$images = foreach ($size in $sizes) { , (Get-Png $size) }
$out = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $edge = [byte]($sizes[$i] % 256)
    $w.Write($edge); $w.Write($edge); $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset); $offset += $images[$i].Length
}
foreach ($image in $images) { $w.Write([byte[]]$image) }
foreach ($project in 'Plain Craft Launcher 2', 'LegacyLauncher') {
    [IO.File]::WriteAllBytes("$root\launcher\$project\Images\icon.ico", $out.ToArray())
    [IO.File]::WriteAllBytes("$root\launcher\$project\Images\icon.png", $images[-1])
}
# Preview: large, and the small sizes as they really are.
if ($args[0]) {
    $p = New-Object Drawing.Bitmap 420, 270; $g = [Drawing.Graphics]::FromImage($p); $g.Clear([Drawing.Color]::White)
    $x = 262; $b = New-Icon 256; $g.DrawImage($b, 4, 4, 256, 256); $b.Dispose()
    foreach ($s in 48, 32, 24, 16) { $b = New-Icon $s; $g.DrawImage($b, $x, 20, $s, $s); $b.Dispose(); $x += $s + 8 }
    $p.Save($args[0]); $g.Dispose(); $p.Dispose()
}
"icon written ($($out.Length) bytes)"
