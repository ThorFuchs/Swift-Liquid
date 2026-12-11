#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Prepare or verify the source-controlled CLI identity for a release build.

This never tags, publishes, contacts Git or accesses the network. A prepared
source archive contains the generated Swift value and is reproducible without
this tool. The version is supplied explicitly by release automation and checked
against the chosen release notes before it can enter the source file.
"""
import argparse
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('action', choices=['prepare', 'verify'])
parser.add_argument('--version', required=True)
parser.add_argument('--notes', required=True, type=Path)
parser.add_argument('--source', type=Path, default=Path('Sources/LiquidCLI/CLIReleaseIdentity.swift'))
parser.add_argument('--binary', type=Path)
args = parser.parse_args()
if not re.fullmatch(r'(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)(?:-[0-9A-Za-z.-]+)?', args.version):
    parser.error('version must be a semantic release version')
notes = args.notes.read_text(encoding='utf-8')
if not re.search(r'(?m)^# .*\b' + re.escape(args.version) + r'\b', notes):
    parser.error('release notes do not identify the supplied version')
source = args.source.read_text(encoding='utf-8')
pattern = r'(?m)^(    static let releaseVersion: String\? = )(?:nil|"[0-9A-Za-z.\-]+")$'
replacement = r'\g<1>"' + args.version + '"'
updated, count = re.subn(pattern, replacement, source)
if count != 1:
    parser.error('source does not contain one recognized release identity')
if args.action == 'prepare':
    args.source.write_text(updated, encoding='utf-8')
else:
    if updated != source:
        parser.error('source identity differs from release metadata')
    if args.binary is None:
        parser.error('--binary is required for verification')
    actual = subprocess.check_output([str(args.binary.resolve()), '--version'], text=True)
    if actual != f'Swift-Liquid {args.version}\n':
        parser.error('executable identity differs from release metadata')
print('CLI release identity matches the supplied release metadata')
