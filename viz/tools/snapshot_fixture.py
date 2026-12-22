#!/usr/bin/env python3
"""Save what a running agentviz serves into static/fixture/, for the page's fixture mode
(http://127.0.0.1:7788/?fixture=1): the page then shows that snapshot instead of live data,
which is handy when working on the page itself.

    python3 tools/snapshot_fixture.py                    # the newest session, its first agent
    python3 tools/snapshot_fixture.py --session 3f2a --agent a1b2c3
    python3 tools/snapshot_fixture.py --url http://127.0.0.1:7789

The snapshot holds your transcripts' text: prompts, tool calls, file contents, results. It is
private. static/fixture/ is in .gitignore; keep it out of anything you publish.
"""
import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), 'static', 'fixture')


def get(base, path, **params):
    query = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    url = f'{base}{path}' + (f'?{query}' if query else '')
    try:
        with urllib.request.urlopen(url, timeout=30) as r:
            return json.load(r)
    except urllib.error.URLError as exc:
        sys.exit(f'snapshot: cannot read {url}: {exc}. Is agentviz running?')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--url', default='http://127.0.0.1:7788', help='the running agentviz')
    ap.add_argument('--session', help='session id or prefix (default: the newest)')
    ap.add_argument('--agent', help='agent id for the drawer (default: the first agent)')
    args = ap.parse_args()
    base = args.url.rstrip('/')

    sessions = get(base, '/api/sessions')
    rows = sessions.get('sessions') or []
    if not rows:
        sys.exit('snapshot: agentviz sees no sessions with agents.')
    session = sessions.get('default')
    if args.session:
        match = [r['id'] for r in rows if r['id'].startswith(args.session)]
        if len(match) != 1:
            sys.exit(f'snapshot: {len(match)} sessions match {args.session!r}.')
        session = match[0]

    state = get(base, '/api/state', session=session, all=1)
    recent = get(base, '/api/state', session=session, all=0)
    agents = state.get('agents') or []
    if not agents:
        sys.exit('snapshot: that session has no agents.')
    agent = args.agent or agents[0]['id']

    events, after = [], None
    while True:
        page = get(base, '/api/agent/events', session=session, id=agent, after=after, limit=500)
        events.extend(page.get('events') or [])
        if page.get('next') is None:
            break
        after = page['next']
    detail = get(base, '/api/agent/detail', session=session, id=agent)

    os.makedirs(OUT, exist_ok=True)
    files = {
        'sessions.json': {'sessions': [r for r in rows if r['id'] == session], 'default': session},
        'state.json': state,
        'state_recent.json': recent,
        'events.json': {'id': agent, 'total': len(events), 'events': events, 'next': None},
        'detail.json': detail,
    }
    for name, data in files.items():
        with open(os.path.join(OUT, name), 'w', encoding='utf-8') as f:
            json.dump(data, f)
    print(f'Saved session {session[:8]}, agent {agent}, {len(events)} events, to {OUT}.')
    print('Open http://127.0.0.1:7788/?fixture=1 to see it. It holds your transcripts: keep it private.')


if __name__ == '__main__':
    main()
