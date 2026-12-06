#!/bin/bash
set -euo pipefail

sdk=${1:?请指定 SDK 目录}
version=2.10.1
sha256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
mkdir -p "$sdk"
cd "$sdk"
curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" \
    --output Sparkle.tar.xz
printf '%s  Sparkle.tar.xz\n' "$sha256" | shasum -a 256 --check
tar -xf Sparkle.tar.xz
