<#
.SYNOPSIS
Build the backend on this PC, send it to the server, switch over and clean up.

.DESCRIPTION
1. Pulls the latest main (rebase) unless -NoPull. Refuses a dirty work tree.
2. Runs go vet and go test unless -SkipTests.
3. Builds the Linux release with build-release.ps1, stamped with the commit.
4. Uploads it over SSH (key auth only), checks the SHA-256 and region data.
5. Stops the service, backs up the database, points `current` at the new
   release and starts it again. If /healthz fails, it rolls back.
6. Keeps only the current and previous release and the newest database
   backups on the server, and empties the upload inbox.

.EXAMPLE
./scripts/deploy.ps1
./scripts/deploy.ps1 -NoPull -SkipTests
#>
param(
    [string]$Server = 'homelab',
    [string]$AppDir = '.local/share/tel-iseng',
    [string]$Service = 'tel-iseng',
    [string]$PublicUrl = 'https://tel-iseng.my.id',
    [ValidateSet('amd64', 'arm64')]
    [string]$Architecture = 'amd64',
    [int]$KeepReleases = 2,
    [int]$KeepBackups = 2,
    [switch]$NoPull,
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$backendDir = Split-Path -Parent $PSScriptRoot
$repoDir = Split-Path -Parent $backendDir
# Git for Windows ships a tar that cannot write the archive; use the Windows one.
$env:PATH = "$env:SystemRoot\System32;$env:PATH"

function Step($text) { Write-Host "==> $text" -ForegroundColor Cyan }
function Run([scriptblock]$block, [string]$what) {
    & $block
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)." }
}

Push-Location -LiteralPath $repoDir
try {
    if (git status --porcelain) { throw 'Work tree has uncommitted changes. Commit or stash them first.' }
    $branch = git rev-parse --abbrev-ref HEAD
    if ($branch -ne 'main') { throw "On branch '$branch'. Deploy from main." }
    if (-not $NoPull) {
        Step 'Pulling latest main'
        Run { git pull --rebase origin main } 'git pull'
    }
    $commit = (git rev-parse --short HEAD).Trim()
} finally {
    Pop-Location
}

Push-Location -LiteralPath $backendDir
try {
    if (-not $SkipTests) {
        Step 'Running go vet and go test'
        Run { go vet ./... } 'go vet'
        Run { go test ./... } 'go test'
    }

    Step "Building release $commit for linux/$Architecture"
    $archive = (& (Join-Path $PSScriptRoot 'build-release.ps1') -Architecture $Architecture -Version $commit | Select-Object -Last 1)
    $archiveName = Split-Path -Leaf $archive
    $hashFile = "$archive.sha256"
    $releaseId = (Get-Content -LiteralPath $hashFile -Raw).Substring(0, 16)

    Step "Uploading to $Server"
    Run { ssh -o BatchMode=yes $Server "mkdir -p $AppDir/inbox" } 'ssh mkdir'
    Run { scp -o BatchMode=yes -q $archive $hashFile "${Server}:$AppDir/inbox/" } 'scp'

    Step 'Switching the server to the new release'
    $remote = @'
set -eu
app="$1"; archive="$2"; id="$3"; service="$4"; keep_releases="$5"; keep_backups="$6"
cd "$HOME/$app"
(cd inbox && sha256sum -c "$archive.sha256" >/dev/null)
rm -rf "releases/$id.tmp"
mkdir -p "releases/$id.tmp"
tar -xzf "inbox/$archive" -C "releases/$id.tmp"
chmod 700 "releases/$id.tmp/server"
DATA_DIR="releases/$id.tmp/data" "releases/$id.tmp/server" check-data
rm -rf "releases/$id"
mv "releases/$id.tmp" "releases/$id"

prev="$(readlink current || true)"
addr="$(grep -E '^ADDR=' .env | cut -d= -f2-)"
systemctl --user stop "$service"
cp -a var "var.bak-$(date +%Y%m%d-%H%M%S)"
ln -sfn "releases/$id" current
systemctl --user start "$service"

healthy=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsS "http://$addr/healthz" >/dev/null 2>&1; then healthy=1; break; fi
  sleep 1
done
if [ "$healthy" -ne 1 ]; then
  echo "health check failed; rolling back to $prev" >&2
  if [ -n "$prev" ]; then
    ln -sfn "$prev" current
    systemctl --user restart "$service"
  fi
  exit 1
fi
echo "live: $(curl -fsS "http://$addr/healthz")"

# Keep the newest releases (current and previous) and database backups.
cur="$(basename "$(readlink current)")"
ls -1t releases | grep -v '\.tmp$' | grep -vx "$cur" | tail -n "+$keep_releases" | while read -r old; do rm -rf "releases/$old"; done
ls -1dt var.bak-* 2>/dev/null | tail -n "+$((keep_backups + 1))" | while read -r old; do rm -rf "$old"; done
rm -f inbox/*
echo "releases: $(ls -1 releases | tr '\n' ' ')"
echo "backups:  $(ls -1d var.bak-* 2>/dev/null | tr '\n' ' ')"
'@
    # Send the script base64-encoded in the command, not on stdin: Windows
    # PowerShell adds a UTF-8 BOM to piped text, which breaks `set -eu`.
    $remote = $remote -replace "`r", ''
    $encoded = [Convert]::ToBase64String([System.Text.UTF8Encoding]::new($false).GetBytes($remote))
    $remoteArgs = "$AppDir $archiveName $releaseId $Service $KeepReleases $KeepBackups"
    Run { ssh -o BatchMode=yes $Server "echo $encoded | base64 -d | bash -s -- $remoteArgs" } 'remote switch'

    Step "Checking $PublicUrl/healthz"
    try {
        $health = Invoke-RestMethod -Uri "$PublicUrl/healthz" -TimeoutSec 20
        Write-Host "public: ok=$($health.ok) version=$($health.version)"
    } catch {
        Write-Warning "Public check failed from this PC ($($_.Exception.Message)). The server itself is healthy; check DNS or Cloudflare."
    }
    Write-Host "Deployed $commit as release $releaseId." -ForegroundColor Green
} finally {
    Pop-Location
}
