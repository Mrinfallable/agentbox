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

When the server is the project's home, `plan` takes a third argument, server-wins: every
difference takes the server's version (nothing is kept, nothing is a conflict).

For pushes, which must not overwrite what changed on the server since the baseline:
  manifest.py refs    <folder>
      the git branches, tags, stash and HEAD in <folder>/.git, read from the files (git
      needn't be installed there), one "name value" line each.
  manifest.py drift   <where> <baseline> <now> <local> <refs-then> <refs-now> <refs-local>
      what changed in the listing <now> since <baseline>, and in the refs <refs-now>
      since <refs-then>, printed as "changed/new/removed <where>". A name <local> (this
      computer, now) has just as <now> has it is left out: a push wouldn't touch it. Any
      path may be "" (no refs check, or no such filter). Exit 3 if anything changed, 4 if
      there is no baseline.
  manifest.py gitplan <refs-here> <refs-server>
      for a pull while the server is home (it brings .git too): the branches and tags that
      differ, as the server's will replace these.
"""
import os
import re
import sys

LIST_RE = re.compile(r'^(\S{10})\s+([\d,.]+)\s+(\d{4}/\d{2}/\d{2})\s+(\d{2}:\d{2}:\d{2})\s(.*)$')
SHOW = 40
SHOW_DRIFT = 20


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
        if perms[0] == 'l':
            # A link's own mode means nothing on Linux, which shows every link as rwxrwxrwx,
            # while macOS keeps one: a Mac's links would look changed on a Linux server.
            perms = 'l'
            if ' -> ' in name:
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


def plan(prefix, baseline_path, mode=''):
    server_wins = mode == 'server-wins'
    server = listing(prefix + '.server') or {}
    local = listing(prefix + '.local') or {}
    base = listing(baseline_path)
    changes = {n: k for n, k in itemized(prefix + '.itemize').items() if k != 'newdir'}
    take = {'changed': [], 'new': [], 'deleted': []}
    keep, conflicts, replaced = [], [], []
    for name in sorted(changes):
        kind = changes[name]
        if base is None:
            take[kind].append(name)
            continue
        local_changed = sig(local, name) != sig(base, name)
        server_changed = sig(server, name) != sig(base, name)
        if not local_changed:
            take[kind].append(name)
        elif server_wins:
            replaced.append(name)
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
    if not (total or keep or conflicts or replaced):
        print('  no differences')
    show('changed on the server', take['changed'])
    show('new on the server', take['new'])
    show('removed on the server', take['deleted'])
    show('kept as they are here (you changed them; the server did not)', keep)
    show('CONFLICTS (changed here and on the server)', conflicts)
    show("changed here: the server's version wins (yours go to the backup)", replaced)
    if server_wins:
        return 0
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


def refs(folder):
    g = os.path.join(folder, '.git')
    if not os.path.isdir(g):        # not a repository, or a worktree (its main one holds the refs)
        return 0
    out = {}
    try:
        for line in read_lines(os.path.join(g, 'packed-refs')):
            if line and line[0] not in '#^' and ' ' in line:
                value, name = line.split(' ', 1)
                out[name] = value
    except FileNotFoundError:
        pass
    for top, _, files in os.walk(os.path.join(g, 'refs')):
        for f in files:
            path = os.path.join(top, f)
            name = os.path.relpath(path, g).replace(os.sep, '/')
            try:                     # a loose ref beats a packed one
                out[name] = read_lines(path)[0].strip()
            except (OSError, IndexError):
                pass
    try:
        out['HEAD'] = read_lines(os.path.join(g, 'HEAD'))[0].strip()
    except (OSError, IndexError):
        pass
    for name in sorted(out):
        if name == 'HEAD' or name == 'refs/stash' or name.startswith(('refs/heads/', 'refs/tags/')):
            print(name, out[name])
    return 0


def read_refs(path):
    """{name: value} from `refs` output, or None if there is no such file or it is "?"
    (the server couldn't read them)."""
    if not path or not os.path.exists(path):
        return None
    out = {}
    for line in read_lines(path):
        if line.strip() == '?':
            return None
        if ' ' in line:
            name, value = line.split(' ', 1)
            out[name] = value
    return out


def ref_label(name):
    if name == 'HEAD':
        return "HEAD (what's checked out)"
    if name == 'refs/stash':
        return 'the stash'
    for prefix, word in (('refs/heads/', 'branch'), ('refs/tags/', 'tag')):
        if name.startswith(prefix):
            return f'{word} {name[len(prefix):]}'
    return name


def differences(then, now, local, kinds):
    """[(kind, name)] for each name whose value differs between <then> and <now>, unless
    <local> has it just as <now> does. kinds: the words for (new, changed, removed). Changed
    and removed come first: they are what a push would lose."""
    found = []
    for name in sorted(set(then) | set(now)):
        value = now.get(name)
        if value == then.get(name) or (local is not None and value == local.get(name)):
            continue
        found.append((kinds[0] if name not in then else kinds[2] if name not in now else kinds[1], name))
    order = {kinds[1]: 0, kinds[2]: 1, kinds[0]: 2}
    return sorted(found, key=lambda kn: order[kn[0]])


def report(found, title, label=str):
    if not found:
        return
    counts = {}
    for kind, _ in found:
        counts[kind] = counts.get(kind, 0) + 1
    print(f'  {title}: ' + ', '.join(f'{n} {k}' for k, n in counts.items()))
    for kind, name in found[:SHOW_DRIFT]:
        print(f'    {kind:8} {label(name)}')
    if len(found) > SHOW_DRIFT:
        print(f'    … and {len(found) - SHOW_DRIFT} more')


def drift(where, baseline_path, now_path, local_path, refs_then, refs_now, refs_local):
    base = listing(baseline_path)
    if base is None:
        return 4
    sigs = lambda entries: {n: v[0] for n, v in entries.items()}
    now = sigs(listing(now_path) or {})
    local = listing(local_path) if local_path else None
    files = differences(sigs(base), now, None if local is None else sigs(local),
                        ('new', 'changed', 'removed'))
    report(files, f'files {where}, since the last push or pull')
    then, current = read_refs(refs_then), read_refs(refs_now)
    git = []
    if then is not None and current is not None:
        git = differences(then, current, read_refs(refs_local), ('new', 'moved', 'removed'))
        report(git, f'git branches and tags {where}, since the last push', ref_label)
    return 3 if files or git else 0


def gitplan(here_path, server_path):
    """For a pull while the server is home: how the server's branches differ from these."""
    here, there = read_refs(here_path) or {}, read_refs(server_path)
    if there is None:
        return 0
    found = differences(here, there, None, ('new', 'moved', 'removed'))
    report(found, "git branches and tags: the server's come too, and win (yours go to the backup)", ref_label)
    return 0


if __name__ == '__main__':
    commands = {'plan': plan, 'applied': applied, 'rebase': rebase, 'refs': refs, 'drift': drift,
                'gitplan': gitplan}
    if len(sys.argv) < 2 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    sys.exit(commands[sys.argv[1]](*sys.argv[2:]))
