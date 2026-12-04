$ErrorActionPreference = 'Stop'
$fontRoot = Join-Path $PSScriptRoot '../assets/fonts'
New-Item -ItemType Directory -Force -Path $fontRoot | Out-Null
$fontEntries = Get-Content (Join-Path $PSScriptRoot 'fonts.json') -Raw | ConvertFrom-Json
foreach ($fontEntry in $fontEntries) {
    $fontPath = Join-Path $fontRoot $fontEntry.name
    if (!(Test-Path -LiteralPath $fontPath) -or (Get-FileHash -LiteralPath $fontPath -Algorithm SHA256).Hash.ToLower() -ne $fontEntry.sha256) {
        Invoke-WebRequest -UseBasicParsing -Uri ('https://fonts.gstatic.com/s/a/' + $fontEntry.sha256 + '.ttf') -OutFile $fontPath
    }
    if ((Get-FileHash -LiteralPath $fontPath -Algorithm SHA256).Hash.ToLower() -ne $fontEntry.sha256 -or (Get-Item -LiteralPath $fontPath).Length -ne $fontEntry.size) {
        throw ('Font verification failed: ' + $fontEntry.name)
    }
}
Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/google/fonts/main/ofl/dmsans/OFL.txt' -OutFile (Join-Path $fontRoot 'OFL-DMSans.txt')
Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/google/fonts/main/ofl/dmserifdisplay/OFL.txt' -OutFile (Join-Path $fontRoot 'OFL-DMSerifDisplay.txt')
Write-Output 'Bundled and verified 20 fonts with redistribution licenses.'
