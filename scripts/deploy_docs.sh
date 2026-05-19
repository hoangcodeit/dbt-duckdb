#!/bin/bash
# Deploy dbt docs to GitHub Pages.
# Run this from the dbt-duckdb/ project root after:
#   dbt docs generate

set -e

REPO_URL="$(git remote get-url origin)"
BRANCH="gh-pages"
BUILD_DIR="target"
DEPLOY_DIR="/tmp/dbt-docs-deploy"

echo "==> Generating dbt docs..."
dbt docs generate

echo "==> Preparing deploy folder..."
rm -rf "$DEPLOY_DIR"
mkdir -p "$DEPLOY_DIR"

# Copy the 3 required files
cp "$BUILD_DIR/index.html"    "$DEPLOY_DIR/"
cp "$BUILD_DIR/catalog.json"  "$DEPLOY_DIR/"
cp "$BUILD_DIR/manifest.json" "$DEPLOY_DIR/"

# GitHub Pages needs this to serve without Jekyll processing
touch "$DEPLOY_DIR/.nojekyll"

echo "==> Deploying to branch: $BRANCH"
cd "$DEPLOY_DIR"
git init -q
git checkout -b "$BRANCH"
git add .
git commit -q -m "Deploy dbt docs $(date '+%Y-%m-%d %H:%M')"
git remote add origin "$REPO_URL"
git push --force origin "$BRANCH"

echo ""
echo "Done! Your docs will be live at:"
echo "  https://<your-github-username>.github.io/<repo-name>/"
echo "(takes ~60 seconds for GitHub Pages to update)"
