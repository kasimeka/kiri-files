#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
version=$(sed -n 's/^  version = "\(.*\)",$/\1/p' extensions/files/manifest.lua)
if ! grep -qF "\"version\": \"$version\"" index.v3.json; then
  echo "index.v3.json does not have version $version of manifest.lua" >&2
  exit 1
fi
rm -rf dist
mkdir -p dist
(cd extensions/files && zip -X -q -r ../../dist/files.kiri . -i '*.lua' -x test.lua)
unzip -l dist/files.kiri
