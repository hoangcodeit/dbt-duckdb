# deploy_docs.ps1
# Run from the dbt-duckdb/ project root:
#   .\scripts\deploy_docs.ps1
#
# One-time setup:
#   1. Create a GitHub repo
#   2. Go to repo Settings → Pages → Source: "Deploy from branch" → Branch: gh-pages
#   3. Set $REPO_URL below to your repo's git URL

param(
    [string]$RepoUrl = ""   # e.g. "https://github.com/hoangcodeit/dbt-docs.git"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Config ────────────────────────────────────────────────
$TargetDir  = "target"
$DeployDir  = "$env:TEMP\dbt-docs-deploy"
$Branch     = "gh-pages"
# ──────────────────────────────────────────────────────────

if (-not $RepoUrl) {
    # Try to read from git remote of current repo
    try { $RepoUrl = git remote get-url origin 2>$null } catch {}
}

if (-not $RepoUrl) {
    Write-Error "No repo URL found. Run: .\scripts\deploy_docs.ps1 -RepoUrl 'https://github.com/you/repo.git'"
    exit 1
}

# Step 1 — generate docs
Write-Host "`n==> Generating dbt docs..." -ForegroundColor Cyan
dbt docs generate
if ($LASTEXITCODE -ne 0) { Write-Error "dbt docs generate failed"; exit 1 }

# Step 2 — verify the 3 required files exist
$required = @("$TargetDir\index.html", "$TargetDir\catalog.json", "$TargetDir\manifest.json")
foreach ($f in $required) {
    if (-not (Test-Path $f)) {
        Write-Error "Missing file: $f — did dbt docs generate succeed?"
        exit 1
    }
}

# Step 3 — prepare a clean deploy folder
Write-Host "==> Preparing deploy folder: $DeployDir" -ForegroundColor Cyan
if (Test-Path $DeployDir) { Remove-Item $DeployDir -Recurse -Force }
New-Item -ItemType Directory -Path $DeployDir | Out-Null

Copy-Item "$TargetDir\index.html"    $DeployDir
Copy-Item "$TargetDir\catalog.json"  $DeployDir
Copy-Item "$TargetDir\manifest.json" $DeployDir

# .nojekyll tells GitHub Pages not to run Jekyll on the folder
New-Item -ItemType File -Path "$DeployDir\.nojekyll" -Force | Out-Null

# Step 4 — git push to gh-pages
Write-Host "==> Pushing to branch: $Branch" -ForegroundColor Cyan

Push-Location $DeployDir
try {
    git init -q
    git checkout -b $Branch
    git add .
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm"
    git commit -q -m "dbt docs: $timestamp"
    git remote add origin $RepoUrl
    git push --force origin $Branch
} finally {
    Pop-Location
}

Write-Host ""
Write-Host "Done! Docs deployed to branch: $Branch" -ForegroundColor Green
Write-Host "GitHub Pages URL (after ~60s):" -ForegroundColor Green

# Parse org/repo from URL for the Pages URL
if ($RepoUrl -match "github\.com[:/](.+?)(?:\.git)?$") {
    $path = $Matches[1] -replace "/", "/"
    $parts = $path -split "/"
    if ($parts.Count -eq 2) {
        Write-Host "  https://$($parts[0]).github.io/$($parts[1])/" -ForegroundColor Yellow
    }
}
