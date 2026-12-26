#requires -Version 7.0
$ErrorActionPreference = 'Stop'

Push-Location (Join-Path $PSScriptRoot '../..')
$previous = $env:SHIORI_SMOKE_DIR
$session = Join-Path ([IO.Path]::GetTempPath()) ("shiori-" + [guid]::NewGuid())
$app = $null
try {
    flutter build windows --no-pub --debug -t tool/player/desktop_smoke.dart
    if ($LASTEXITCODE) { throw 'Flutter could not build the test application.' }

    $bundle = Resolve-Path 'build/windows/x64/runner/Debug'
    $evidence = [IO.Directory]::CreateDirectory((Join-Path $PWD 'build/player-smoke'))
    [void][IO.Directory]::CreateDirectory($session)
    Copy-Item -LiteralPath 'tool/player/color-bars.mp4' -Destination "$session/fixture.mp4"
    $env:SHIORI_SMOKE_DIR = $session
    $app = Start-Process -FilePath "$bundle/shiori.exe" -WorkingDirectory $bundle -PassThru
    if (!$app.WaitForExit(75000)) { throw 'The player test timed out.' }
    if ($app.ExitCode -ne 0 -or !(Test-Path -LiteralPath "$session/passed")) {
        throw "Player verification failed with exit code $($app.ExitCode)."
    }
    Copy-Item -LiteralPath "$session/original.png", "$session/captioned.png" -Destination $evidence.FullName
    Write-Host 'Verified H.264 playback, original and captioned PNGs, resume and seek.'
} finally {
    if ($app -and !$app.HasExited) { $app.Kill() }
    foreach ($file in 'stage.txt', 'error.txt') {
        if (Test-Path -LiteralPath "$session/$file") { Get-Content -LiteralPath "$session/$file" }
    }
    if (Test-Path -LiteralPath $session) { Remove-Item -LiteralPath $session -Recurse -Force }
    $env:SHIORI_SMOKE_DIR = $previous
    Pop-Location
}
