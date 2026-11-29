#!/bin/bash
set -euo pipefail
root=$1
prior=$2
platform=$3
mkdir "$root/build-v3"
tar -xzf "$root/integrated-baseline.tar.gz" -C "$root/build-v3"
corrected=candidate-green
if [ "$platform" = linux ]; then corrected=green-source; fi
bash "$root/tools/build.sh" "$prior/historical" "$root/tools" "$root/build-v3/historical"
bash "$root/tools/build.sh" "$prior/$corrected" "$root/tools" "$root/build-v3/corrected"
bash "$root/tools/build.sh" "$root/build-v3" "$root/tools" "$root/build-v3/integrated"
