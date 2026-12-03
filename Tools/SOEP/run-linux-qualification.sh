#!/bin/bash
set -euo pipefail
root=/home/ubuntu/sp022-work
bundle=$1;commit=$2;label=$3
cd "$root"
git clone --quiet "$bundle" "$label-source"
git -C "$label-source" checkout --quiet "$commit"
mkdir "$label-qualification"
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --cpus 2 --memory 4g --user 1000:1000 --tmpfs /tmp:rw,nosuid,nodev,size=512m -v "$root:/work" -w "/work/$label-source" swift@sha256:23d9b28ad97fb1cf1999edc3a0cb265ee915ed42299a9344e7173d5a6d2b05f4 bash -c '
set -euo pipefail
src=$PWD;out="/work/$1-qualification"
test "$(git rev-parse HEAD)" = "$2";test -z "$(git status --porcelain)"
git log -1 --format="%H %T" > "$out/source-before.txt"
bash Tools/SOEP/qualify.sh "$src" "$out/probes" > "$out/qualify.stdout" 2> "$out/qualify.stderr"
bash Tools/SOEP/run-bounds-controls.sh "$src" "$out/bounds" > "$out/bounds.stdout" 2> "$out/bounds.stderr"
sha256sum "$out/probes/functional" "$out/probes/primitive" "$out/probes/ast" > "$out/binaries.sha256"
test -z "$(git status --porcelain)";git log -1 --format="%H %T" > "$out/source-after.txt"
' bash "$label" "$commit"
