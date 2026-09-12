#!/bin/bash
# Quick look at how a site behaves for rule writing: static fetch size, feeds advertised, DOM outline, and what the engine currently returns.
set -euo pipefail
cd "$(dirname "$0")/.."
URL="$1"
BIN=.build/debug/superscraper
swift build -q --product superscraper
echo "### rules matching"; $BIN rules "$URL" || true
echo "### static probe"; $BIN probe "$URL" --depth 3 | head -60
echo "### engine result"; $BIN scrape "$URL" -v 2>&1 | head -30
