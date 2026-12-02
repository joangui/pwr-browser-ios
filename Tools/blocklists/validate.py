#!/usr/bin/env python3
"""Checks generated rule lists against the regex / option subset WebKit accepts."""
import json, glob, re, sys
PREFIX = r'^[^:]+:(//)?([^/]+\.)?'
TOK = re.compile(r'\.\*|\[/:\]|\[/:\?=&\]|\\[.+?]|[A-Za-z0-9_\-~!@#%&=,;\'"<>`/:]')
TYPES = {'document','image','style-sheet','script','font','raw','svg-document','media','popup'}
bad = 0; total = 0
for f in sorted(glob.glob(sys.argv[1] + '/*-*.json')):
    rules = json.load(open(f))
    for r in rules:
        total += 1
        t, a = r['trigger'], r['action']
        u = t['url-filter']
        body = u
        if body.startswith(PREFIX): body = body[len(PREFIX):]
        elif body.startswith('^'): body = body[1:]
        if body.endswith('$') and not body.endswith('\\$'): body = body[:-1]
        if TOK.sub('', body) != '' or not u.isascii():
            bad += 1; print('REGEX', f, u); continue
        if 'if-domain' in t and 'unless-domain' in t: bad += 1; print('BOTH', r)
        for k in ('if-domain', 'unless-domain'):
            for d in t.get(k, []):
                if not re.match(r'^\*[a-z0-9.-]+$', d): bad += 1; print('DOMAIN', d)
        if not set(t.get('resource-type', [])) <= TYPES: bad += 1; print('TYPE', t)
        if a['type'] not in ('block', 'ignore-previous-rules', 'css-display-none'): bad += 1
        if a['type'] == 'css-display-none' and not a.get('selector'): bad += 1
print(f'{total} rules, {bad} problems')
sys.exit(1 if bad else 0)
