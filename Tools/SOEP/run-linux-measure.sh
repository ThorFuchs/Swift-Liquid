#!/bin/bash
set -euo pipefail
root=/home/ubuntu/sp022-work
label=$1
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --cpus 2 --memory 4g --user 1000:1000 --tmpfs /tmp:rw,nosuid,nodev,size=512m --mount type=bind,src=/usr/bin/python3.12,dst=/usr/bin/python3,readonly --mount type=bind,src=/usr/lib/python3.12,dst=/usr/lib/python3.12,readonly -v "$root:/work" -v /home/ubuntu/sp01-work:/history:ro -w "/work/$label-source" swift@sha256:23d9b28ad97fb1cf1999edc3a0cb265ee915ed42299a9344e7173d5a6d2b05f4 python3 Tools/SOEP/measure.py "/work/$label-qualification/probes/primitive" "/work/$label-qualification/probes/ast" /history/build-sp01-v3/historical/probe "/work/$label-measurements"
