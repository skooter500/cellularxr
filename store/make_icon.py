import math, colorsys, sys
out = sys.argv[1]

N = int(sys.argv[3]) if len(sys.argv) > 3 else 3  # voxels span -N..N
import random
SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 7
rnd = random.Random(SEED)
oct_ = set()
for x in range(0, N+1):
    for y in range(0, N+1):
        for z in range(0, N+1):
            r = math.sqrt(x*x+y*y+z*z) / (N*1.2)
            if rnd.random() < 0.62*(1-r) + 0.12:
                oct_.add((x, y, z))
cells = sorted({(sx*x, sy*y, sz*z) for (x, y, z) in oct_ for sx in (1, -1) for sy in (1, -1) for sz in (1, -1)})
C30, S30 = math.cos(math.pi/6), 0.5
def proj(x, y, z, s, cx, cy):
    return (cx + (x - z)*C30*s, cy + (x + z)*S30*s - y*s)

def col(c, shade):
    t = ((c[0]+c[2])*0.5 - c[1] + 1.5*N) / (3.0*N)   # screen-vertical: top 0 .. bottom 1
    h = (0.86 - 0.36*t) % 1.0          # pink/magenta at the top -> blue -> cyan at the bottom
    r, g, b = colorsys.hls_to_rgb(h, 0.55, 1.0)
    return '#%02x%02x%02x' % tuple(int(255*min(1, v*shade)) for v in (r, g, b))

def art(cx, cy, s, glow=True):
    o = []
    if glow:
        o.append(f'<defs><filter id="glow" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="{s*0.9:.1f}"/></filter></defs>')
        o.append('<g filter="url(#glow)" opacity="0.55">' + vox(cx, cy, s, stroke=False) + '</g>')
    # bounding wireframe cube (vector-display look)
    h = N + 0.5
    P = {k: proj(*k, s, cx, cy) for k in [(a, b, c) for a in (-h, h) for b in (-h, h) for c in (-h, h)]}
    edges = [(p, q) for p in P for q in P if p < q and sum(1 for i in range(3) if p[i] != q[i]) == 1]
    for p, q in edges:
        back = p[0] == -h and q[0] == -h or p[2] == -h and q[2] == -h or (p[1] == -h and q[1] == -h)
        hidden = (-h in (p[0],)) and (-h in (q[0],)) or False
        (x1, y1), (x2, y2) = P[p], P[q]
        o.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="#7fe8ff" stroke-opacity="0.55" stroke-width="{s*0.07:.2f}" stroke-linecap="round"/>')
    o.append(vox(cx, cy, s))
    return '\n'.join(o)

def vox(cx, cy, s, stroke=True):
    o = []
    # voxels, back to front
    for c in sorted(cells, key=lambda c: (c[0]+c[2]+c[1], c[1])):
        x, y, z = c
        a, b = x-0.5, x+0.5; d, e = y-0.5, y+0.5; f, g = z-0.5, z+0.5
        faces = [
            ([(a, e, f), (b, e, f), (b, e, g), (a, e, g)], 1.15),   # top
            ([(b, d, f), (b, e, f), (b, e, g), (b, d, g)], 0.80),   # +x
            ([(a, d, g), (b, d, g), (b, e, g), (a, e, g)], 0.55),   # +z
        ]
        for pts, sh in faces:
            pp = ' '.join('%.1f,%.1f' % proj(*p, s, cx, cy) for p in pts)
            st = f' stroke="#05060c" stroke-width="{s*0.06:.2f}" stroke-linejoin="round"' if stroke else ''
            o.append(f'<polygon points="{pp}" fill="{col(c, sh)}"{st}/>')
    return '\n'.join(o)

def bg(W, rx):
    return (f'<defs><radialGradient id="g" cx="50%" cy="45%" r="65%">'
            f'<stop offset="0" stop-color="#1b2140"/><stop offset="0.6" stop-color="#0b0d1a"/><stop offset="1" stop-color="#04050a"/></radialGradient></defs>'
            f'<rect width="{W}" height="{W}" rx="{rx}" fill="url(#g)"/>')

def svg(W, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{W}" viewBox="0 0 {W} {W}">\n{body}\n</svg>\n'

W = 512
s_full = W*0.86 / ((2*N+1)*2)   # cube fits ~86% of the height
cy = W*0.5
open(f'{out}/icon_full.svg', 'w').write(svg(W, bg(W, 0) + art(W/2, cy, s_full)))
open(f'{out}/icon_rounded.svg', 'w').write(svg(W, bg(W, W*0.16) + art(W/2, cy, s_full)))
# adaptive foreground: art inside the central 66% safe zone, transparent elsewhere
open(f'{out}/icon_fg.svg', 'w').write(svg(W, art(W/2, cy, s_full*0.62)))
open(f'{out}/icon_bg.svg', 'w').write(svg(W, bg(W, 0)))
