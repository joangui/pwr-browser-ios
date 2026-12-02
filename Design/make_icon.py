import subprocess, sys
def svg(v):
    cx, cy = 512, 440
    R, r = 296, 168
    sw = R - r; rm = (R + r) / 2
    st, sb = 50, 72
    y0 = cy + r * 0.6; y1 = cy + R + 6
    pal = {
      'A': dict(bg=('#18224a', '#090d1f'), ring=('#ffd27e', '#ff8a3d', '#ef4f2a'), core=('#fffaf0', '#ffe0a3', '#ffb347'), beam='#ffb347'),
      'B': dict(bg=('#1a2448', '#080c1c'), ring=('#fffdf8', '#ffeacf', '#f2bb85'), core=('#fff8e6', '#ffcf7a', '#ff9440'), beam='#ff9a45'),
    }[v]
    slot = f"M{cx-st},{y0} L{cx+st},{y0} L{cx+sb},{y1} L{cx-sb},{y1} Z"
    full = 'filterUnits="userSpaceOnUse" x="-100" y="-100" width="1224" height="1224"'
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <linearGradient id="bg" x1="0.1" y1="0" x2="0.45" y2="1"><stop offset="0" stop-color="{pal['bg'][0]}"/><stop offset="1" stop-color="{pal['bg'][1]}"/></linearGradient>
  <radialGradient id="halo" cx="{cx}" cy="{cy+40}" r="560" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="{pal['beam']}" stop-opacity="0.28"/><stop offset="0.5" stop-color="{pal['beam']}" stop-opacity="0.07"/><stop offset="1" stop-color="{pal['beam']}" stop-opacity="0"/></radialGradient>
  <linearGradient id="ring" x1="0.1" y1="0" x2="0.9" y2="1">
    <stop offset="0" stop-color="{pal['ring'][0]}"/><stop offset="0.5" stop-color="{pal['ring'][1]}"/><stop offset="1" stop-color="{pal['ring'][2]}"/></linearGradient>
  <radialGradient id="core" cx="{cx}" cy="{cy-20}" r="{r}" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="{pal['core'][0]}"/><stop offset="0.55" stop-color="{pal['core'][1]}"/><stop offset="1" stop-color="{pal['core'][2]}"/></radialGradient>
  <linearGradient id="flow" x1="0" y1="{cy}" x2="0" y2="1024" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="{pal['core'][1]}" stop-opacity="1"/><stop offset="0.33" stop-color="{pal['beam']}" stop-opacity="0.95"/>
    <stop offset="0.48" stop-color="{pal['beam']}" stop-opacity="0.45"/><stop offset="0.75" stop-color="{pal['beam']}" stop-opacity="0.12"/><stop offset="1" stop-color="{pal['beam']}" stop-opacity="0"/></linearGradient>
  <filter id="b40" {full}><feGaussianBlur stdDeviation="38"/></filter>
  <filter id="b18" {full}><feGaussianBlur stdDeviation="18"/></filter>
  <filter id="b6" {full}><feGaussianBlur stdDeviation="6"/></filter>
  <filter id="shadow" {full}><feDropShadow dx="0" dy="20" stdDeviation="24" flood-color="#000" flood-opacity="0.5"/></filter>
  <mask id="cut" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#fff"/><path d="{slot}" fill="#000"/></mask>
  <radialGradient id="inner" cx="{cx}" cy="{cy}" r="{r}" gradientUnits="userSpaceOnUse">
    <stop offset="0.82" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#7a2a00" stop-opacity="0.16"/></radialGradient>
</defs>
<rect width="1024" height="1024" fill="url(#bg)"/>
<rect width="1024" height="1024" fill="url(#halo)"/>
<!-- light pouring out of the opened O: a widening, fading cone -->
<path d="M{cx-sb},{y1-30} L{cx+sb},{y1-30} L{cx+330},1080 L{cx-330},1080 Z" fill="url(#flow)" opacity="0.45" filter="url(#b40)"/>
<path d="M{cx-st},{y0} L{cx+st},{y0} L{cx+sb+4},{y1} L{cx+190},1060 L{cx-190},1060 L{cx-sb-4},{y1} Z" fill="url(#flow)" opacity="0.75" filter="url(#b18)"/>
<path d="M{cx-st+4},{y0} L{cx+st-4},{y0} L{cx+sb},{y1} L{cx+96},{y1+70} L{cx-96},{y1+70} L{cx-sb},{y1} Z" fill="url(#flow)" opacity="0.9" filter="url(#b6)"/>
<!-- the glowing counter: the round head of a keyhole -->
<circle cx="{cx}" cy="{cy}" r="{r+18}" fill="{pal['core'][1]}" opacity="0.55" filter="url(#b18)"/>
<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#core)"/>
<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#inner)"/>
<!-- the O, opened by the keyhole slot -->
<g filter="url(#shadow)"><circle cx="{cx}" cy="{cy}" r="{rm}" fill="none" stroke="url(#ring)" stroke-width="{sw}" mask="url(#cut)"/></g>
<path d="M{cx-R+26},{cy-30} A{R-26},{R-26} 0 0 1 {cx+R-90},{cy-200}" fill="none" stroke="#fff" stroke-opacity="0.35" stroke-width="14" stroke-linecap="round" filter="url(#b6)"/>
</svg>'''
for v in sys.argv[1:] or ['A', 'B']:
    open(f'./v2-{v}.svg', 'w').write(svg(v))
    subprocess.run(['rsvg-convert', '-w', '1024', '-h', '1024', f'./v2-{v}.svg', '-o', f'./v2-{v}.png'], check=True)
