#!/usr/bin/env python3
"""Builds Obert's content blockers from the EasyList family of filter lists.

Converts Adblock Plus filter syntax into WebKit content-rule-list JSON:
  * network rules  (||host^, /path/, $third-party, $script, $domain=…)  -> "block" / "ignore-previous-rules"
  * element hiding (##selector, example.com##selector, #@#…)            -> "css-display-none"
Only the subset that WebKit can express safely is converted; everything else is skipped
(extended selectors, regex filters, redirects, scriptlets…). Output is split into files of at
most MAX_RULES rules, plus a manifest the app reads.

usage: build.py EASYLIST_REPO EASYLIST_SPANISH_REPO OUT_DIR
"""
import glob
import hashlib
import json
import os
import re
import sys
from collections import defaultdict
from datetime import datetime, timezone

try:
    import soupsieve
except ImportError:  # validation is best-effort without it
    soupsieve = None

MAX_RULES = 40000
CSS_BATCH = 200

# ---------------------------------------------------------------- sources
def sources(el, es):
    def tpl(name):
        out = []
        for line in open(os.path.join(el, name), encoding='utf-8'):
            m = re.match(r'%include easylist:(.+)%', line.strip())
            if m and 'template_header' not in m.group(1):
                out.append(os.path.join(el, m.group(1)))
        return out
    notif = sorted(f for f in glob.glob(os.path.join(el, 'fanboy-addon', 'fanboy_notifications_*.txt')) if 'uBO' not in f)
    return {
        'ads': tpl('easylist.template') + sorted(glob.glob(os.path.join(es, 'easylistspanish', '*.txt'))),
        'privacy': tpl('easyprivacy.template'),
        'annoyances': tpl('fanboy-newsletter.template') + tpl('fanboy-social.template') + notif,
    }

# ---------------------------------------------------------------- helpers
TYPE_MAP = {
    'script': 'script', 'image': 'image', 'stylesheet': 'style-sheet', 'css': 'style-sheet', 'font': 'font',
    'media': 'media', 'subdocument': 'document', 'frame': 'document', 'xmlhttprequest': 'raw', 'xhr': 'raw',
    'websocket': 'raw', 'ping': 'raw', 'other': 'raw', 'object': 'raw', 'popup': 'popup',
    'document': 'document', 'doc': 'document',
}
IGNORED_OPTS = {'important', 'match-case', 'all', 'collapse', '~collapse'}
UNSUPPORTED_OPTS = ('csp', 'redirect', 'redirect-rule', 'removeparam', 'rewrite', 'replace', 'header', 'permissions',
                    'badfilter', 'sitekey', 'webrtc', 'genericblock', 'empty', 'mp4', 'denyallow', 'method', 'to',
                    'urltransform', 'urlskip', 'inline-script', 'inline-font', 'cname', 'strict1p', 'strict3p',
                    'ipaddress', 'uritransform', 'reason')
EXTENDED = (':-abp-', ':has-text', ':contains', ':-soup', ':matches-', ':xpath', ':upward', ':remove', ':style',
            ':watch-attr', ':min-text-length', ':others', ':if(', ':if-not', ':nth-ancestor', ':matches-path', ':-ext-')
DOMAIN_RE = re.compile(r'^[a-z0-9*.-]+$')
URL_CHARS = re.compile(r'^[\x21-\x7e]+$')


def norm_domain(d):
    d = d.strip().lower().lstrip('.')
    if d.endswith('.*'):  # "google.*" entity syntax: not expressible
        return None
    try:
        d = d.encode('idna').decode('ascii')
    except Exception:
        return None
    return d if d and DOMAIN_RE.match(d) and '*' not in d else None


def split_domains(spec, sep):
    inc, exc = [], []
    for raw in spec.split(sep):
        raw = raw.strip()
        if not raw:
            continue
        neg = raw.startswith('~')
        d = norm_domain(raw[1:] if neg else raw)
        if d is None:
            return None, None
        (exc if neg else inc).append(d)
    return inc, exc


def to_regex(p):
    """ABP URL pattern -> WebKit-safe regex (only . * + ? [] () ^ $ and escapes are used)."""
    if len(p) > 2 and p.startswith('/') and p.endswith('/'):
        return None  # raw regex filters: WebKit's dialect is too limited to trust them
    if not URL_CHARS.match(p) or re.search(r'[{}()\[\]\\$]', p) or '|' in p.strip('|'):
        return None
    domain = p.startswith('||')
    start = not domain and p.startswith('|')
    p = p[2:] if domain else p[1:] if start else p
    end = p.endswith('|')
    if end:
        p = p[:-1]
    if domain:
        # the host must start the pattern
        if not p or not re.match(r'[a-z0-9]', p, re.I):
            return None
    while p.startswith('*') and not domain:
        p, start = p[1:], False
    while p.endswith('*'):
        p, end = p[:-1], False
    literal = re.sub(r'[*^|]', '', p)
    if len(literal) < (3 if domain else 4):
        return None
    out = []
    host_done = not domain
    for ch in p:
        if ch == '*':
            out.append('.*')
            host_done = True
        elif ch == '^':
            out.append('[/:]' if not host_done else '[/:?=&]')
            host_done = True
        elif ch in '.+?{}()[]\\$|':
            out.append('\\' + ch)
        elif ch == '/':
            out.append('/')
            host_done = True
        else:
            out.append(ch)
    rx = ''.join(out)
    if domain:
        rx = r'^[^:]+:(//)?([^/]+\.)?' + rx
    elif start:
        rx = '^' + rx
    if end:
        rx += '$'
    return rx


def selector_ok(sel):
    if not sel or len(sel) > 1000 or not sel.isascii():
        return False
    low = sel.lower()
    if any(x in low for x in EXTENDED):
        return False
    if soupsieve is not None:
        try:
            soupsieve.compile(sel)
        except Exception:
            return False
    return True


# ---------------------------------------------------------------- conversion
class Group:
    def __init__(self, name):
        self.name = name
        self.blocks, self.allows = [], []
        self.generic = []                                 # selectors, ordered
        self.generic_exc = defaultdict(set)               # selector -> domains where it must not apply
        self.generic_off = set()                          # whole selector disabled
        self.specific = defaultdict(list)                 # frozenset(domains) -> selectors
        self.nohide = set()                               # $elemhide / $generichide sites
        self.seen = set()
        self.skipped = 0

    def add_line(self, line):
        line = line.strip()
        if not line or line.startswith('!') or line.startswith('['):
            return
        if re.search(r'#[@?$%]?#|#@[$?]#', line):
            return self.add_cosmetic(line)
        self.add_network(line)

    # --- element hiding
    def add_cosmetic(self, line):
        m = re.match(r'^([^#]*)(##|#@#)(.+)$', line)
        if not m or line.startswith('#?#') or '#?#' in line or '#$#' in line or '#%#' in line:
            self.skipped += 1
            return
        domains, kind, sel = m.group(1), m.group(2), m.group(3).strip()
        if sel.startswith('+js') or sel.startswith('^') or not selector_ok(sel):
            self.skipped += 1
            return
        inc, exc = split_domains(domains, ',') if domains else ([], [])
        if inc is None:
            self.skipped += 1
            return
        if kind == '#@#':
            if not inc:
                self.generic_off.add(sel)
            else:
                self.generic_exc[sel].update(inc)
            return
        if inc:
            self.specific[frozenset(inc)].append(sel)
        else:
            self.generic.append(sel)
            if exc:
                self.generic_exc[sel].update(exc)

    # --- network
    def add_network(self, line):
        allow = line.startswith('@@')
        if allow:
            line = line[2:]
        pattern, opts = line, ''
        m = re.match(r'^(.*?)\$([^$/]*)$', line)
        if m and not (line.startswith('/') and line.endswith('/')):
            pattern, opts = m.group(1), m.group(2)
        types, neg_types, load, inc, exc = [], False, None, [], []
        case = False
        hide_only = False
        for o in [x.strip() for x in opts.split(',') if x.strip()]:
            key = o.split('=', 1)[0].lower()
            bare = key.lstrip('~')
            if key in ('domain', 'from'):
                inc, exc = split_domains(o.split('=', 1)[1], '|')
                if inc is None:
                    self.skipped += 1
                    return
            elif key in ('third-party', '3p'):
                load = 'third-party'
            elif key in ('~third-party', '1p', 'first-party', '~3p'):
                load = 'first-party'
            elif key == 'match-case':
                case = True
            elif key in ('elemhide', 'generichide', 'ehide', 'ghide', 'specifichide', 'shide'):
                hide_only = True
            elif bare in TYPE_MAP:
                if key.startswith('~'):
                    neg_types = True
                else:
                    types.append(TYPE_MAP[bare])
            elif key in IGNORED_OPTS:
                pass
            elif key in UNSUPPORTED_OPTS or key.startswith('~'):
                self.skipped += 1
                return
            else:
                self.skipped += 1
                return
        if neg_types:
            self.skipped += 1
            return
        if hide_only:
            if allow:
                host = re.match(r'^\|\|([a-z0-9.-]+)\^?$', pattern, re.I)
                for d in (inc or ([host.group(1).lower()] if host else [])):
                    self.nohide.add(d)
            return
        if allow and 'document' in types and not pattern.strip('|*^'):
            pattern = '*'
        rx = '.*' if pattern in ('*', '') and (inc or allow) else to_regex(pattern)
        if rx is None:
            self.skipped += 1
            return
        if allow and types == ['document']:
            # @@||site^$document : nothing is blocked on that site
            host = re.match(r'^\|\|([a-z0-9.-]+)\^?$', pattern, re.I)
            if host:
                rx, inc, types = '.*', [host.group(1).lower()], []
        trig = {'url-filter': rx}
        if case:
            trig['url-filter-is-case-sensitive'] = True
        if types:
            trig['resource-type'] = sorted(set(types))
        if load:
            trig['load-type'] = [load]
        if inc:
            trig['if-domain'] = ['*' + d for d in sorted(set(inc))]
        elif exc:
            trig['unless-domain'] = ['*' + d for d in sorted(set(exc))]
        rule = {'trigger': trig, 'action': {'type': 'ignore-previous-rules' if allow else 'block'}}
        key = json.dumps(rule, sort_keys=True)
        if key in self.seen:
            return
        self.seen.add(key)
        (self.allows if allow else self.blocks).append(rule)

    # --- output
    def css_rules(self):
        rules = []
        plain, by_exc = [], defaultdict(list)
        done = set()
        for s in self.generic:
            if s in done or s in self.generic_off:
                continue
            done.add(s)
            if s in self.generic_exc:
                by_exc[frozenset(self.generic_exc[s])].append(s)
            else:
                plain.append(s)
        for i in range(0, len(plain), CSS_BATCH):
            rules.append({'trigger': {'url-filter': '.*'},
                          'action': {'type': 'css-display-none', 'selector': ', '.join(plain[i:i + CSS_BATCH])}})
        for doms, sels in by_exc.items():
            for i in range(0, len(sels), CSS_BATCH):
                rules.append({'trigger': {'url-filter': '.*', 'unless-domain': ['*' + d for d in sorted(doms)]},
                              'action': {'type': 'css-display-none', 'selector': ', '.join(sels[i:i + CSS_BATCH])}})
        if self.nohide:
            rules.append({'trigger': {'url-filter': '.*', 'if-domain': ['*' + d for d in sorted(self.nohide)]},
                          'action': {'type': 'ignore-previous-rules'}})
        for doms, sels in sorted(self.specific.items(), key=lambda kv: sorted(kv[0])):
            sels = [s for s in dict.fromkeys(sels) if not (self.generic_exc.get(s, set()) & doms)]
            for i in range(0, len(sels), CSS_BATCH):
                rules.append({'trigger': {'url-filter': '.*', 'if-domain': ['*' + d for d in sorted(doms)]},
                              'action': {'type': 'css-display-none', 'selector': ', '.join(sels[i:i + CSS_BATCH])}})
        return rules


def write(out_dir, name, rules, manifest, group, kind):
    data = json.dumps(rules, separators=(',', ':'), ensure_ascii=True)
    path = os.path.join(out_dir, name + '.json')
    with open(path, 'w') as f:
        f.write(data)
    manifest.append({'file': name, 'group': group, 'kind': kind, 'rules': len(rules),
                     'hash': hashlib.sha256(data.encode()).hexdigest()[:12]})


def main():
    el, es, out_dir = sys.argv[1:4]
    os.makedirs(out_dir, exist_ok=True)
    for old in glob.glob(os.path.join(out_dir, '*.json')):
        os.remove(old)
    manifest, stats = [], {}
    for gname, files in sources(el, es).items():
        g = Group(gname)
        for f in files:
            if not os.path.exists(f):
                print(f'  missing {f}', file=sys.stderr)
                continue
            for line in open(f, encoding='utf-8', errors='ignore'):
                g.add_line(line)
        # network: blocks split in chunks, every chunk carries all the exceptions
        per = MAX_RULES - len(g.allows)
        chunks = [g.blocks[i:i + per] for i in range(0, len(g.blocks), per)] or [[]]
        for n, chunk in enumerate(chunks, 1):
            if chunk:
                write(out_dir, f'{gname}-network-{n}', chunk + g.allows, manifest, gname, 'network')
        css = g.css_rules()
        for n in range(0, len(css), MAX_RULES):
            write(out_dir, f'{gname}-cosmetic-{n // MAX_RULES + 1}', css[n:n + MAX_RULES], manifest, gname, 'cosmetic')
        stats[gname] = dict(block=len(g.blocks), allow=len(g.allows), css_rules=len(css),
                            generic=len(g.generic), specific=sum(len(v) for v in g.specific.values()), skipped=g.skipped)
    with open(os.path.join(out_dir, 'manifest.json'), 'w') as f:
        json.dump({'generated': datetime.now(timezone.utc).strftime('%Y-%m-%d'), 'lists': manifest}, f, indent=1)
    print(json.dumps(stats, indent=1))


if __name__ == '__main__':
    main()
