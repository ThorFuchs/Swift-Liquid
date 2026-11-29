#!/bin/bash
set -euo pipefail
root=$1
prior=$2
platform=$3
tools=$(cd "$(dirname "$0")" && pwd)
mkdir "$root/build-sp01-v3"
tar -xzf "$root/integrated-baseline.tar.gz" -C "$root/build-sp01-v3"
corrected=candidate-green
if [ "$platform" = linux ]; then corrected=green-source; fi
bash "$tools/build.sh" "$prior/historical" "$tools" "$root/build-sp01-v3/historical"
bash "$tools/build.sh" "$prior/$corrected" "$tools" "$root/build-sp01-v3/corrected"
bash "$tools/build.sh" "$root/build-sp01-v3" "$tools" "$root/build-sp01-v3/integrated"
