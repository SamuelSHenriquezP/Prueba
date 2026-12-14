param(
    [Parameter(Mandatory = $true)]
    [string] $Landmarks
)

$ErrorActionPreference = 'Stop'
$inputDirectory = (Resolve-Path -LiteralPath $Landmarks).Path
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $asset = Join-Path (Get-Location) 'assets/templates.json'
    $original = [IO.File]::ReadAllBytes($asset)
    $json = dart --packages=.dart_tool/package_config.json tool/lsc50.dart $inputDirectory pack-all 0.46 0.05
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron preparar las plantillas de LSC50.' }
    $joined = $json -join [Environment]::NewLine
    $null = ConvertFrom-Json -InputObject $joined
    try {
        [IO.File]::WriteAllText($asset, $joined)
        flutter build apk --release --no-pub
        if ($LASTEXITCODE -ne 0) { throw 'Falló la compilación del APK de prueba.' }
        Copy-Item -LiteralPath 'build/app/outputs/flutter-apk/app-release.apk' -Destination 'build/senas-lsc50-local.apk' -Force
    } finally {
        [IO.File]::WriteAllBytes($asset, $original)
    }
    flutter build apk --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Falló la recompilación del APK normal.' }
} finally {
    Pop-Location
}
