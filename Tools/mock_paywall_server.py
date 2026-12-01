"""Fake paywalled news pages used to demo/test the paywall engine in the iOS simulator."""
import http.server, ssl, threading, json, random
from http.cookies import SimpleCookie

import sys
class _L:
    def write(self, x): sys.stdout.write(x); sys.stdout.flush()
LOG = _L()
random.seed(1)
WORDS = 'river lantern quiet market harbor orchard winter signal meadow copper engine valley garden station thunder pocket ribbon canvas'.split()
def para(i):
    return f'Paragraph {i}: ' + ' '.join(random.choice(WORDS) for _ in range(55)) + '.'
FULL = [para(i) for i in range(1, 13)]
TEASER = FULL[:2]
P = lambda ps: '\n'.join(f'<p>{p}</p>' for p in ps)
HEAD = '<meta charset="utf-8"><title>{t}</title>'

def page(title, body, head=''):
    return f'<!doctype html><html><head>{HEAD.format(t=title)}{head}</head><body><nav><a href="#">Subscribe</a></nav>{body}</body></html>'

WALL = '<div class="paywall-box" style="height:160px;background:#eee"><h3>{msg}</h3><button>Subscribe</button></div>'

def soft():
    js = '''<style>.pw-hidden{display:none}</style><script>setTimeout(()=>{document.querySelectorAll('article p').forEach((p,i)=>{if(i>1)p.classList.add('pw-hidden')});
    const o=document.createElement('div');o.className='paywall-modal';o.style.cssText='position:fixed;inset:0;z-index:999;background:rgba(255,255,255,.95)';
    o.innerHTML='<h2>Subscriu-te per continuar llegint</h2>';document.body.appendChild(o);document.body.style.overflow='hidden'},800)</script>'''
    return page('Soft wall story', f'<article><h1>Soft wall story</h1>{P(FULL)}</article>{js}')

def metered(views, extra_head=''):
    if views >= 3:
        return page('Metered story', f'<article><h1>Metered story</h1>{P(TEASER)}</article>' + WALL.format(msg="You've reached your limit of free articles"), extra_head)
    return page('Metered story', f'<article><h1>Metered story</h1>{P(FULL)}</article>', extra_head)

def overlay():
    js = """<script>setTimeout(()=>{const o=document.createElement('div');o.id='paywall-overlay';o.style.cssText='position:fixed;inset:0;z-index:999;background:rgba(255,255,255,.97)';
    o.innerHTML='<h2>Subscribe to continue reading</h2>';document.body.appendChild(o);document.body.style.overflow='hidden'},800)</script>"""
    return page('Overlay story', f'<article><h1>Overlay story</h1>{P(FULL)}</article>{js}')

def jsonld():
    ld = json.dumps({"@context": "https://schema.org", "@type": "NewsArticle", "headline": "JSON-LD story",
                     "isAccessibleForFree": False, "articleBody": '\n\n'.join(FULL)})
    return page('JSON-LD story', f'<article><h1>JSON-LD story</h1>{P(TEASER)}</article><div id="paywall" style="height:120px">Suscríbete para seguir leyendo</div>',
                f'<script type="application/ld+json">{ld}</script>')

def arc():
    gc = {"headlines": {"basic": "Arc story"}, "content_elements": [{"type": "text", "content": p} for p in FULL]}
    return page('Arc story', f'<article><h1>Arc story</h1>{P(TEASER)}</article>' + WALL.format(msg='Contingut exclusiu per a subscriptors') +
                f'<script>window.Fusion=window.Fusion||{{}};Fusion.globalContent={json.dumps(gc)};Fusion.spa=false;</script>')

def hard():
    return page('Hard story', f'<article><h1>Hard story</h1>{P(TEASER)}</article>' + WALL.format(msg='Subscribe to continue reading'))

def free():
    return page('Free story', f'<article><h1>Free story</h1>{P(FULL)}</article><div class="paywall-template" style="display:none">Subscribe to continue reading</div>')

class News(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        path = self.path.split('?')[0]
        ck = SimpleCookie(self.headers.get('Cookie') or '')
        views = int(ck['views'].value) if 'views' in ck else 0
        LOG.write(f'NEWS {path} cookie={"yes" if self.headers.get("Cookie") else "no"} views={views} mode={self.headers.get("Sec-Fetch-Mode")}\n')
        tp = '<script src="https://cdn.tinypass.com/pw.js"></script>'
        body = {'/soft': soft, '/overlay': overlay, '/jsonld': jsonld, '/arc': arc, '/hard': hard, '/free': free,
                '/metered': lambda: metered(views), '/scripted': lambda: metered(views, tp)}.get(path)
        self.send_response(200 if body else 404)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        if path in ('/metered', '/scripted'): self.send_header('Set-Cookie', f'views={views+1}; Path=/')
        self.end_headers()
        self.wfile.write((body() if body else 'nope').encode())


if __name__ == '__main__':
    http.server.ThreadingHTTPServer(('127.0.0.1', 8080), News).serve_forever()
