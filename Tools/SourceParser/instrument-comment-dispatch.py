#!/usr/bin/env python3
"""Insert a diagnostic counter into a disposable FrameTape source shadow."""
from pathlib import Path
import sys

if len(sys.argv) != 3:
    raise SystemExit("usage: instrument-comment-dispatch.py INPUT OUTPUT")
source = Path(sys.argv[1]).read_text()
needle = "                    while cursor.position < cursor.bytes.count && !blocks.isEmpty {\n"
if source.count(needle) != 1:
    raise SystemExit("unexpected FrameTape shape; refusing instrumentation")
source = source.replace(needle, needle + "                        CommentDispatchCounter.record()\n")
destination = Path(sys.argv[2])
if destination.exists():
    raise SystemExit("refusing to overwrite an existing source shadow")
destination.write_text(source)
