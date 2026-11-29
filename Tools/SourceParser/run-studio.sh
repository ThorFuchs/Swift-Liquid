#!/bin/bash
# The runtime snapshot contains the byte-verified integrated Sources/Liquid.
set -euo pipefail
root=$1
integrated_snapshot=$2
tools=$(cd "$(dirname "$0")" && pwd)
bash "$tools/build.sh" "$integrated_snapshot" "$tools" "$root/green-build"
