#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Adapted from Swift-JSON's test_cli_program.sh; Copyright 2026 Thor Fuchs.
# Installs a packaged liquid into an empty directory and runs it there with an empty
# environment. Needs only sh, tar and coreutils, so it runs in a fresh system image:
#   docker run --rm --network none -v "$PWD:/w:ro" debian:12-slim sh /w/Scripts/test_cli_program.sh /w/swift-liquid-….tar.gz
set -eu
archive=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/opt" "$work/path" "$work/data" "$work/data/partials"
tar -xzf "$archive" -C "$work/opt"
set -- "$work"/opt/*
[ $# -eq 1 ] || { echo "Expected one top directory"; exit 1; }
root=$1
# Homebrew links the program into a directory on the path, also under its short name.
ln -s "$root/bin/liquid" "$work/path/liquid"
ln -s "$root/bin/liquid" "$work/path/lqc"
cd "$work/data"
count=0
# check NAME STATUS EXPECTED-OUTPUT PROGRAM ARGUMENT...
check() {
  name=$1 status=$2 expected=$3
  shift 3
  actual=0
  output=$(env -i "PATH=$work/path" "$@" 2>"$work/stderr") || actual=$?
  if [ "$actual" -ne "$status" ] || [ "$output" != "$expected" ]; then
    echo "FAILED $name: exit $actual, output: $output"; cat "$work/stderr"; exit 1
  fi
  count=$((count + 1))
}
version=$(basename "$root" | sed 's/^swift-liquid-//; s/-[a-z]*-[a-z0-9_]*$//')
check version 0 "Swift-Liquid $version" liquid --version
check short-name 0 "Swift-Liquid $version" lqc --version
printf '{"name":"Ada","price":2.5,"day":"2026-12-25"}' >context.json
printf 'Hello, {{ name | upcase }}! {{ price | times: 2 }}' >page.liquid
check render 0 'Hello, ADA! 5.0' liquid render page.liquid --data context.json
# Date formatting and Unicode need the data linked in with Foundation.
printf '{{ day | date: "%%A, %%d %%B %%Y" }} {{ "stra\303\237e" | upcase }}' >date.liquid
check date 0 'Friday, 25 December 2026 STRASSE' liquid render date.liquid --data context.json
printf '<p>{{ name }}</p>' >partials/card.liquid
printf "{%% render 'card', name: name %%}" >partial.liquid
check partial 0 '<p>Ada</p>' liquid render partial.liquid --data context.json --partials partials
check output-file 0 '' liquid render page.liquid --data context.json --output page.txt
[ "$(cat page.txt)" = 'Hello, ADA! 5.0' ]
check valid 0 'Valid Liquid template.' liquid validate page.liquid
printf '{%% if %%}' >broken.liquid
check syntax-error 4 '' liquid validate broken.liquid
check missing-input 3 '' liquid render absent.liquid
check usage 2 '' liquid render
[ -s "$root/LICENSE" ] && [ -s "$root/NOTICE" ] && [ -s "$root/Licenses/Swift-JSON/LICENSE" ]
echo "CLI_PROGRAM passed checks=$count version=$version system=$(uname -sm)"
