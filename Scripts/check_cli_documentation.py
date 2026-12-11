#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run the command examples from Documentation/CLI.md with isolated inputs."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

binary = str(Path(sys.argv[1]).resolve())
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    (root / 'greeting.liquid').write_text('Hello, {{ name | escape }}!', encoding='utf-8')
    (root / 'context.json').write_text('{"name":"Ada"}', encoding='utf-8')
    (root / 'partials').mkdir()
    commands = [
        (['render', 'greeting.liquid', '--data', 'context.json'], 'Hello, Ada!'),
        (['validate', 'greeting.liquid', '--syntax-mode', 'strict'], 'Valid Liquid template.\n'),
        (['inspect', 'template', 'greeting.liquid', '--format', 'json'], None),
        (['inspect', 'dependencies', 'greeting.liquid', '--partials', './partials', '--format', 'json'], None),
    ]
    for args, expected in commands:
        result = subprocess.run([binary, *args], cwd=root, capture_output=True, text=True)
        assert result.returncode == 0 and not result.stderr, (args, result.returncode, result.stderr)
        if expected is not None:
            assert result.stdout == expected, (args, result.stdout)
        else:
            assert json.loads(result.stdout)['schemaVersion'] == 1
print('Four documented CLI examples passed.')
