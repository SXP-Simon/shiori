#requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Destination
)

$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath $Bundle).FullName
$target = [IO.Path]::GetFullPath($Destination, $PWD.ProviderPath)
if (![IO.Directory]::Exists($root) -or [IO.Path]::GetExtension($target) -ine '.zip' -or
    $target.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Specify a bundle directory and a ZIP destination outside it.'
}

# Reject links before touching the Flutter release copy. Both Windows workflows
# package this directory, and the hashes below must reflect the filtered assets.
$link = Get-ChildItem -LiteralPath $root -Recurse -Force -Attributes ReparsePoint | Select-Object -First 1
if ($link) { throw "Linked path: $($link.FullName)" }
# The native build must retain the original Mozilla bundle byte for byte.
$echPath = Join-Path $root 'ech_http.dll'
$roots = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../.dart_tool/shiori/ech_http-0.2.4/src/cacert.pem'))
$dll = [IO.File]::ReadAllBytes($echPath)
$latin1 = [Text.Encoding]::GetEncoding(28591)
if (!$latin1.GetString($dll).Contains($latin1.GetString($roots), [StringComparison]::Ordinal)) {
    throw 'The packaged ech_http.dll is missing the original CA bundle.'
}
$assets = Join-Path $root 'data/flutter_assets'
if (Test-Path -LiteralPath $assets -PathType Container) {
    & dart (Join-Path $PSScriptRoot 'android/filter_assets.dart') $assets
    if ($LASTEXITCODE) { throw "Asset filtering failed with exit code $LASTEXITCODE." }
}

$files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
$directories = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($item in Get-ChildItem -LiteralPath $root -Recurse -Force) {
    $name = [IO.Path]::GetRelativePath($root, $item.FullName).Replace('\', '/')
    if ($item.PSIsContainer) {
        [void]$directories.Add("$name/")
    } else {
        $files.Add($name, (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash)
    }
}
$count = $files.Count
if (!$count) { throw 'The bundle is empty.' }

# A fresh sibling archive prevents stale entries and keeps the old ZIP until verified.
$parent = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
$temp = Join-Path $parent.FullName "shiori-$([guid]::NewGuid()).zip"
$command = Get-Command 7z.exe -CommandType Application -ErrorAction SilentlyContinue
$sevenZip = if ($command) { $command.Source } else { "$env:ProgramFiles\7-Zip\7z.exe" }
try {
    Push-Location -LiteralPath $root
    try {
        if ([IO.File]::Exists($sevenZip)) {
            # Explicitly use standard Deflate for Windows' built-in ZIP support.
            & $sevenZip a -tzip -mm=Deflate -mx=9 -mmt=4 -bsp0 $temp '.\*'
            if ($LASTEXITCODE) { throw "7-Zip failed with exit code $LASTEXITCODE." }
        } else {
            Compress-Archive -Path '.\*' -DestinationPath $temp
        }
    } finally { Pop-Location }

    $zip = [IO.Compression.ZipFile]::OpenRead($temp)
    try {
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($directories.Remove($name) -and !$entry.Length) { continue }
            if (!$files.ContainsKey($name)) { throw "Unexpected or duplicate ZIP entry: $name" }
            $stream = $entry.Open()
            try { $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            finally { $stream.Dispose() }
            if ($hash -cne $files[$name]) { throw "ZIP content mismatch: $name" }
            [void]$files.Remove($name)
        }
        if ($files.Count) { throw "ZIP is missing $($files.Count) of $count files." }
    } finally { $zip.Dispose() }

    [IO.File]::Move($temp, $target, $true)
    Write-Host "Verified $count files in $target"
} finally { [IO.File]::Delete($temp) }
