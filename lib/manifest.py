#!/usr/bin/env python3
"""agentbox's bookkeeping for pulls: a three-way comparison of file listings.

Every listing comes from `rsync --list-only` run with the same filters as the transfer, so
the comparison covers exactly what rsync would copy. The baseline is the state both machines
last agreed on: this computer's files at the last push, updated at each pull.

For each file a pull would touch:
  - unchanged here since the baseline     -> take the server's version
  - changed here, unchanged on the server -> keep yours (excluded from the copy)
  - changed on both sides                 -> conflict

  manifest.py plan    <prefix> <baseline>
      reads <prefix>.server, <prefix>.local and <prefix>.itemize (an rsync dry run);
      writes <prefix>.keep (rsync exclude patterns), <prefix>.keep-names and
      <prefix>.conflicts. Exit 3 if there are conflicts, 4 if there is no baseline.
  manifest.py applied <applied.txt> <prefix>
      from the real run's itemized output, writes <prefix>.changed, .new-files,
      .new-dirs (deepest first) and .removed, for the summary and the rollback script.
  manifest.py rebase  <local-after> <server> <keep-names> <baseline-out>
      the new baseline: this computer's files after the pull, except that kept files
      take the server's entry (the server still has that version).
"""
import os
import re
import sys

LIST_RE = re.compile(r'^(\S{10})\s+([\d,.]+)\s+(\d{4}/\d{2}/\d{2})\s+(\d{2}:\d{2}:\d{2})\s(.*)$')
SHOW = 40


def read_lines(path):
    with open(path, encoding='utf-8', errors='surrogateescape') as f:
        return [line.rstrip('\n') for line in f]


def listing(path):
    """{name: (signature, raw line)} for the files and links in an rsync --list-only output,
    or None if there is no such file. Folders are left out."""
    if not os.path.exists(path):
        return None
    out = {}
    for line in read_lines(path):
        m = LIST_RE.match(line)
        if not m:
            continue
        perms, size, day, clock, name = m.groups()
        if perms[0] == 'd':
            continue
        extra = ''
        if perms[0] == 'l' and ' -> ' in name:
            name, extra = name.split(' -> ', 1)
        # Size without separators: rsync versions differ on "1,234" vs "1234".
        out[name] = ((perms, size.replace(',', '').replace('.', ''), day, clock, extra), line)
    return out


def sig(entries, name):
    hit = entries.get(name)
    return hit[0] if hit else None


def itemized(path):
    """{name: 'new' | 'changed' | 'deleted' | 'newdir'} from rsync --itemize-changes output."""
    out = {}
    for line in read_lines(path):
        if len(line) < 13 or line[11] != ' ':
            continue
        code, name = line[:11], line[12:]
        if code.startswith('*deleting'):
            if not name.endswith('/'):
                out[name] = 'deleted'
            continue
        kind, what = code[0], code[1]
        if kind == '.' or kind == 'h':      # attributes only, or a hard link
            continue
        if what == 'd':
            if code[2:] == '+' * 9:
                out[name.rstrip('/')] = 'newdir'
            continue
        if what == 'L' and ' -> ' in name:
            name = name.split(' -> ', 1)[0]
        out[name] = 'new' if code[2:] == '+' * 9 else 'changed'
    return out


def pattern(name):
    """An anchored rsync exclude pattern matching exactly this name."""
    if re.search(r'[*?\[]', name):
        name = re.sub(r'([*?\[\\])', r'\\\1', name)
    return '/' + name


def show(title, names):
    if not names:
        return
    print(f'  {title}: {len(names)}')
    for n in names[:SHOW]:
        print(f'    {n}')
    if len(names) > SHOW:
        print(f'    … and {len(names) - SHOW} more')


def plan(prefix, baseline_path):
    server = listing(prefix + '.server') or {}
    local = listing(prefix + '.local') or {}
    base = listing(baseline_path)
    changes = {n: k for n, k in itemized(prefix + '.itemize').items() if k != 'newdir'}
    take = {'changed': [], 'new': [], 'deleted': []}
    keep, conflicts = [], []
    for name in sorted(changes):
        kind = changes[name]
        if base is None:
            take[kind].append(name)
            continue
        local_changed = sig(local, name) != sig(base, name)
        server_changed = sig(server, name) != sig(base, name)
        if not local_changed:
            take[kind].append(name)
        elif not server_changed:
            keep.append(name)
        else:
            conflicts.append(name)
    with open(prefix + '.keep', 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.writelines(pattern(n) + '\n' for n in keep)
    with open(prefix + '.keep-names', 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.writelines(n + '\n' for n in keep)
    with open(prefix + '.conflicts', 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.writelines(n + '\n' for n in conflicts)

    total = sum(len(v) for v in take.values())
    if not (total or keep or conflicts):
        print('  no differences')
    show('changed on the server', take['changed'])
    show('new on the server', take['new'])
    show('removed on the server', take['deleted'])
    show('kept as they are here (you changed them; the server did not)', keep)
    show('CONFLICTS (changed here and on the server)', conflicts)
    if base is None:
        print('  (no record of a push from this computer, so edits made here could not be told apart)')
        return 4
    return 3 if conflicts else 0


def applied(path, prefix):
    changes = itemized(path)
    groups = {'changed': [], 'new': [], 'deleted': [], 'newdir': []}
    for name, kind in changes.items():
        groups[kind].append(name)
    outs = {'.changed': groups['changed'], '.new-files': groups['new'],
            '.removed': groups['deleted'],
            '.new-dirs': sorted(groups['newdir'], key=lambda n: n.count('/'), reverse=True)}
    for ext, names in outs.items():
        with open(prefix + ext, 'w', encoding='utf-8', errors='surrogateescape') as f:
            f.writelines(n + '\n' for n in names)
    return 0


def rebase(after_path, server_path, keep_path, out_path):
    after = listing(after_path) or {}
    server = listing(server_path) or {}
    for name in read_lines(keep_path):
        if not name:
            continue
        if name in server:
            after[name] = server[name]
        else:
            after.pop(name, None)
    tmp = out_path + '.tmp'
    with open(tmp, 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.writelines(raw + '\n' for _, raw in after.values())
    os.replace(tmp, out_path)
    return 0


if __name__ == '__main__':
    commands = {'plan': plan, 'applied': applied, 'rebase': rebase}
    if len(sys.argv) < 2 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    sys.exit(commands[sys.argv[1]](*sys.argv[2:]))
