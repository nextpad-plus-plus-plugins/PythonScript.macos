#!/bin/bash
# Fetches the full Boost 1.90.0 header tree used to BUILD the plugin and its
# static Boost.Python (gitignored; ~180MB unpacked).
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -d vendor/boost-full/boost ]; then echo "vendor/boost-full already present"; exit 0; fi
TMP=$(mktemp -d)
curl -sL -o "$TMP/boost.tar.gz" https://archives.boost.io/release/1.90.0/source/boost_1_90_0.tar.gz
tar -xzf "$TMP/boost.tar.gz" -C "$TMP" boost_1_90_0/boost
mkdir -p vendor/boost-full
mv "$TMP/boost_1_90_0/boost" vendor/boost-full/boost
rm -rf "$TMP"
echo "Extracted vendor/boost-full/boost"
