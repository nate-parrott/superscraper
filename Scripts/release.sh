#!/bin/bash
# Build the rules bundle and publish it as a GitHub release asset.
# Usage: Scripts/release.sh [tag]   (default tag: rules-YYYYMMDD-HHMM)
# The engine downloads https://github.com/<owner>/superscraper/releases/latest/download/superscraper-rules.zip
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${1:-rules-$(date -u +%Y%m%d-%H%M)}"
swift build -q --product superscraper
.build/debug/superscraper rules > /dev/null            # validates every rule file
.build/debug/superscraper bundle --output dist/superscraper-rules.zip
gh release create "$TAG" dist/superscraper-rules.zip --title "Rules $TAG" --notes "Superscraper rules bundle built from $(git rev-parse --short HEAD)." --latest
echo "Published $TAG"
