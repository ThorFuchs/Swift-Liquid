#!/bin/bash
set -euo pipefail
root=$1
prior=$2
platform=$3
mkdir "$root/build-v4"
tar -xzf "$root/integrated-baseline.tar.gz" -C "$root/build-v4"
corrected=candidate-green
if [ "$platform" = linux ]; then corrected=green-source; fi
bash "$root/tools/build.sh" "$prior/historical" "$root/tools" "$root/build-v4/historical"
bash "$root/tools/build.sh" "$prior/$corrected" "$root/tools" "$root/build-v4/corrected"
bash "$root/tools/build.sh" "$root/build-v4" "$root/tools" "$root/build-v4/integrated"
