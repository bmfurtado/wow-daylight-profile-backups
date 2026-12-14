# Draws the plugin's sidebar icon: a clock inside an arrow turning back.
# 64x64 on clear, in Daylight UI's blue-to-orange sweep. The plugin registers
# with a white color so Daylight UI's tint leaves the sweep as drawn.
import math, struct, sys, zlib

N, SS = 64, 6
CX, CY, R, HALF = 33.5, 33.0, 21.0, 2.6
START, END = 150.0, -140.0          # the ring, clockwise from START, y up
TIP = 188.0                          # where the arrow's point reaches

def seg(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)

def at(deg, r=R):
    a = math.radians(deg)
    return CX + r * math.cos(a), CY - r * math.sin(a)

def tri(px, py, pts):
    sign = None
    for i in range(3):
        ax, ay = pts[i]; bx, by = pts[(i + 1) % 3]
        c = (bx - ax) * (py - ay) - (by - ay) * (px - ax)
        if c != 0:
            if sign is None: sign = c > 0
            elif (c > 0) != sign: return False
    return True

HEAD = [at(TIP), at(START, R - 9.5), at(START, R + 9.5)]
ENDS = [at(END)]

def inside(px, py):
    d = math.hypot(px - CX, py - CY)
    ang = math.degrees(math.atan2(CY - py, px - CX))
    if abs(d - R) <= HALF and END <= ang <= START: return True
    for ex, ey in ENDS:
        if math.hypot(px - ex, py - ey) <= HALF: return True
    if tri(px, py, HEAD): return True
    if seg(px, py, CX, CY, CX, CY - 12.5) <= HALF: return True
    if seg(px, py, CX, CY, CX + 8.5, CY + 5.5) <= HALF: return True
    return False

def png(path, w, h, rows):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    raw = b"".join(b"\x00" + bytes(r) for r in rows)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

# Daylight UI's sweep (blue, purple, pink, orange), left to right and a little
# downhill, across the drawing's own width.
SWEEP = [(0x1e, 0x90, 0xff), (0xa2, 0x5e, 0xc7), (0xe6, 0x5a, 0x72), (0xff, 0x9a, 0x1f)]
LEFT, RIGHT, SLANT = 7.0, 58.0, 0.25

def sweep(x, y):
    t = (x + SLANT * (y - N / 2) - LEFT) / (RIGHT - LEFT)
    t = max(0.0, min(1.0, t)) * (len(SWEEP) - 1)
    i = min(len(SWEEP) - 2, int(t))
    f = t - i
    return [round(SWEEP[i][k] + (SWEEP[i + 1][k] - SWEEP[i][k]) * f) for k in range(3)]

# The drawing at `size` pixels a side: rows of RGBA. `bg` (r, g, b) fills behind
# it; without one the picture is clear there. `inset` shrinks the drawing
# toward the middle (1 = edge to edge).
def render(size, bg=None, inset=1.0):
    rows = []
    for y in range(size):
        row = []
        for x in range(size):
            hit = 0
            for sy in range(SS):
                for sx in range(SS):
                    px = ((x + (sx + 0.5) / SS) / size - 0.5) / inset * N + N / 2
                    py = ((y + (sy + 0.5) / SS) / size - 0.5) / inset * N + N / 2
                    if inside(px, py): hit += 1
            a = hit / (SS * SS)
            ink = sweep(((x + 0.5) / size - 0.5) / inset * N + N / 2, ((y + 0.5) / size - 0.5) / inset * N + N / 2)
            if bg:
                row += [round(bg[i] + (ink[i] - bg[i]) * a) for i in range(3)] + [255]
            else:
                row += ink + [round(255 * a)]
        rows.append(row)
    return rows

# python tools/icon.py icon.png [logo.png]
#   icon.png: 64x64 on clear, what the game loads.
#   logo.png: 400x400 on a dark square, for a project page.
png(sys.argv[1], N, N, render(N))
if len(sys.argv) > 2:
    png(sys.argv[2], 400, 400, render(400, (24, 22, 20), 0.78))
