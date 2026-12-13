param(
    [ValidateSet('amd64', 'arm64')]
    [string]$Architecture = 'amd64',

    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string]$Version = 'dev'
)

$ErrorActionPreference = 'Stop'
$backendDir = Split-Path -Parent $PSScriptRoot
$outputDir = Join-Path $backendDir 'dist'
$tempDir = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)
$stage = Join-Path $tempDir ("tel-iseng-release-" + [guid]::NewGuid().ToString('N'))
$regionStage = Join-Path $stage 'data/regions'
$archiveName = "tel-iseng-linux-$Architecture.tar.gz"
$archive = Join-Path $outputDir $archiveName

$previousGoOS = $env:GOOS
$previousGoArch = $env:GOARCH
$previousCgo = $env:CGO_ENABLED

New-Item -ItemType Directory -Path $regionStage, $outputDir -Force | Out-Null
Push-Location -LiteralPath $backendDir
try {
    $env:GOOS = 'linux'
    $env:GOARCH = $Architecture
    $env:CGO_ENABLED = '0'
    $binary = Join-Path $stage 'server'
    go build -trimpath -buildvcs=false -ldflags "-s -w -X main.version=$Version" -o $binary ./cmd/server
    if ($LASTEXITCODE -ne 0) { throw 'Release build failed.' }

    $packFiles = @('region.json', 'shelters.json', 'routes.geojson', 'contacts.json')
    foreach ($region in Get-ChildItem -LiteralPath (Join-Path $backendDir 'data/regions') -Directory) {
        $target = Join-Path $regionStage $region.Name
        New-Item -ItemType Directory -Path $target | Out-Null
        foreach ($file in $packFiles) {
            Copy-Item -LiteralPath (Join-Path $region.FullName $file) -Destination $target
        }
        $hazardZones = Join-Path $region.FullName 'hazard_zones.geojson'
        if (Test-Path -LiteralPath $hazardZones) {
            Copy-Item -LiteralPath $hazardZones -Destination $target
        }
    }

    $nationalData = Join-Path $backendDir 'data/national'
    if (Test-Path -LiteralPath $nationalData) {
        Copy-Item -LiteralPath $nationalData -Destination (Join-Path $stage 'data/national') -Recurse
    }

    $stagedArchive = Join-Path $stage $archiveName
    tar -czf $stagedArchive -C $stage server data
    if ($LASTEXITCODE -ne 0) { throw 'Release archive failed.' }
    Copy-Item -LiteralPath $stagedArchive -Destination $archive -Force
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath "$archive.sha256" -Value "$hash  $archiveName" -Encoding ASCII
    Write-Output $archive
} finally {
    $env:GOOS = $previousGoOS
    $env:GOARCH = $previousGoArch
    $env:CGO_ENABLED = $previousCgo
    Pop-Location
    if ((Split-Path -Parent ([IO.Path]::GetFullPath($stage))) -eq $tempDir -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
