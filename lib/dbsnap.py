#!/usr/bin/env python3
"""agentbox's SQLite helpers: consistent snapshots, and a fingerprint of what a database holds.

A snapshot is made with SQLite's backup API, so it is consistent even while an app has the
database open (its -wal included). Two snapshots of the same content are the same bytes, apart
from a few header fields that say which SQLite wrote the file and how often: the fingerprint
leaves those out, so a laptop and a server with different SQLite versions agree.

  dbsnap.py snap SRC DST           a consistent copy of SRC in DST
  dbsnap.py fp FILE                the fingerprint of FILE (a snapshot)
  dbsnap.py check PATH...          for each PATH that exists: "FINGERPRINT PATH", from a
                                   snapshot made and removed here
  dbsnap.py export DIR PATH...     for each PATH that exists: a snapshot in DIR/N.db (N its
                                   place in the list), and "FINGERPRINT N.db PATH"

agentbox runs it on either machine, the server's copy read from stdin (python3 - ...).
"""
import hashlib
import os
import sqlite3
import sys
import tempfile
import urllib.parse

# Header fields that change with the writer, not the content: the file change counter (24),
# version-valid-for (92) and the SQLite version that last wrote the file (96).
WRITER_FIELDS = ((24, 28), (92, 100))


def snap(src, dst):
    s = sqlite3.connect('file:' + urllib.parse.quote(src) + '?mode=ro', uri=True)
    try:
        d = sqlite3.connect(dst)
        try:
            s.backup(d)
        finally:
            d.close()
    finally:
        s.close()


def fp(path):
    with open(path, 'rb') as f:
        data = bytearray(f.read())
    for a, b in WRITER_FIELDS:
        if len(data) >= b:
            data[a:b] = bytes(b - a)
    return hashlib.sha256(data).hexdigest()


def check(*paths):
    with tempfile.TemporaryDirectory(prefix='agentbox-db-') as d:   # private (0700)
        for path in paths:
            if not os.path.isfile(path):
                continue
            tmp = os.path.join(d, 'snap.db')
            snap(path, tmp)
            print(fp(tmp), path)
            os.unlink(tmp)
    return 0


def export(folder, *paths):
    for i, path in enumerate(paths):
        if not os.path.isfile(path):
            continue
        dst = os.path.join(folder, f'{i}.db')
        snap(path, dst)
        os.chmod(dst, 0o600)
        print(fp(dst), f'{i}.db', path)
    return 0


def main(argv):
    if len(argv) >= 3 and argv[0] == 'snap':
        snap(argv[1], argv[2])
        return 0
    if len(argv) == 2 and argv[0] == 'fp':
        print(fp(argv[1]))
        return 0
    if argv and argv[0] == 'check':
        return check(*argv[1:])
    if len(argv) >= 2 and argv[0] == 'export':
        return export(*argv[1:])
    sys.exit(__doc__)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
