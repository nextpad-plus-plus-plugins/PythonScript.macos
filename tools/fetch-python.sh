#!/bin/bash
# Fetches the relocatable CPython runtime this plugin embeds (gitignored).
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="20261215"
ASSET="cpython-3.14.11+${TAG}-aarch64-apple-darwin-install_only.tar.gz"
mkdir -p python-runtime
if [ -d python-runtime/python ]; then echo "python-runtime/python already present"; exit 0; fi
TMP=$(mktemp -d)
gh release download "$TAG" -R astral-sh/python-build-standalone -p "$ASSET" -D "$TMP"
tar -xzf "$TMP/$ASSET" -C python-runtime
rm -rf "$TMP"
echo "Extracted python-runtime/python"
