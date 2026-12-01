"""Reads `docker image inspect` JSON on stdin and prints the names, from the
list in FILE, of the images last tagged (or, with no tag time, created)
before CUTOFF (Unix seconds). Used by cleanup.sh.

    docker image inspect NAME... | python3 -I old-images.py CUTOFF FILE
"""
import datetime
import json
import re
import sys


def seconds(stamp):
    """RFC 3339 (any fraction, Z or offset) to Unix seconds; None if unset."""
    if not stamp or stamp.startswith('0001-'):
        return None
    stamp = re.sub(r'\.\d+', '', stamp).replace('Z', '+00:00')
    try:
        return datetime.datetime.fromisoformat(stamp).timestamp()
    except ValueError:
        return None


cutoff = int(sys.argv[1])
with open(sys.argv[2]) as f:
    wanted = set(f.read().split())
try:
    images = json.load(sys.stdin)
except ValueError:
    images = []
for image in images:
    when = seconds((image.get('Metadata') or {}).get('LastTagTime')) or seconds(image.get('Created'))
    if when is None or when >= cutoff:
        continue
    for tag in image.get('RepoTags') or []:
        if tag in wanted:
            print(tag)
