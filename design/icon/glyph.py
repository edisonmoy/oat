"""Draws Oat's cursive O and writes it out for the icons.

The O is a copperplate capital: a forward-slanted oval drawn counter-
clockwise from the top, shaded on the left down-stroke with a hairline on
the right, finishing in a loop tucked under the top. It is generated as a
pen stroke of varying width, so there is no font involved.

    python3 design/icon/glyph.py && node design/icon/render.js

writes glyph.svg and glyph-bold.svg (for small sizes) here, and the menu
bar image as a vector PDF into the asset catalog.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "../../Sources/Oat/Assets.xcassets")

A, B = 200.0, 300.0            # half width and half height of the oval
SLANT = math.radians(16)       # forward slant
RHO, LOOP = 88.0, 292.0        # radius of the top loop, and how far it turns
START, OVAL_END = 100.0, 450.0  # the oval runs from just left of the top, once round
END = OVAL_END + LOOP


def center(t):
    """Point on the stroke's centerline at t degrees."""
    if t <= OVAL_END:
        th = math.radians(t)
        return A * math.cos(th), B * math.sin(th)
    # From the top, heading left: curl down and round under the top,
    # tightening so the loop crosses itself and ends inside the oval.
    phi = t - OVAL_END
    rho = RHO * (1 - 0.35 * phi / LOOP)
    c = math.radians(90 + phi)
    return rho * math.cos(c), (B - RHO) + rho * math.sin(c) + (RHO - rho) * 0.6


def width(t, hair, shade):
    if t > OVAL_END:
        return hair
    s = max(0.0, math.cos(math.radians(t - 185)))      # shade: left side, mid-height
    w = hair + (shade - hair) * s ** 1.6
    if t < START + 30:
        w *= 0.55 + 0.45 * (t - START) / 30              # thin entry
    return w


def shear(x, y):
    return x + y * math.tan(SLANT), y


def outline(hair, shade, step=0.5):
    """The stroke as one closed polygon plus its two round caps (x right, y up)."""
    ts = [START + i * step for i in range(int((END - START) / step) + 1)]
    left, right = [], []
    for t in ts:
        x0, y0 = center(t)
        x1, y1 = center(t + step / 2)
        n = math.hypot(x1 - x0, y1 - y0) or 1
        nx, ny = -(y1 - y0) / n, (x1 - x0) / n
        w = width(t, hair, shade) / 2
        left.append(shear(x0 + nx * w, y0 + ny * w))
        right.append(shear(x0 - nx * w, y0 - ny * w))
    caps = [(*shear(*center(t)), width(t, hair, shade) / 2) for t in (ts[0], ts[-1])]
    return left + right[::-1], caps


def circle(cx, cy, r, clockwise, n=48):
    sign = -1 if clockwise else 1
    return [(cx + r * math.cos(sign * 2 * math.pi * i / n), cy + r * math.sin(sign * 2 * math.pi * i / n))
            for i in range(n)]


def area(poly):
    return sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(poly, poly[1:] + poly[:1])) / 2


def shapes(hair, shade):
    """Closed polygons, all wound the same way so a nonzero fill unions them."""
    poly, caps = outline(hair, shade)
    clockwise = area(poly) < 0
    return [poly] + [circle(cx, cy, r, clockwise) for cx, cy, r in caps]


def svg(polys):
    d = " ".join("M " + " L ".join("%.1f %.1f" % (512 + x, 512 - y) for x, y in p) + " Z" for p in polys)
    return '<path fill-rule="nonzero" d="%s"/>' % d


def pdf(polys, height=18.0, pad=0.5):
    """A one-page vector PDF of the glyph, `height` points tall."""
    xs = [x for p in polys for x, _ in p]
    ys = [y for p in polys for _, y in p]
    scale = (height - 2 * pad) / (max(ys) - min(ys))
    w = round((max(xs) - min(xs)) * scale + 2 * pad, 2)

    def pt(x, y):
        return "%.3f %.3f" % ((x - min(xs)) * scale + pad, (y - min(ys)) * scale + pad)
    ops = []
    for p in polys:
        ops.append(pt(*p[0]) + " m")
        ops += [pt(*q) + " l" for q in p[1:]]
        ops.append("h")
    content = ("0 g\n" + "\n".join(ops) + "\nf\n").encode()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %s %s] /Contents 4 0 R /Resources << >> >>"
         % (w, height)).encode(),
        b"<< /Length %d >>\nstream\n" % len(content) + content + b"endstream",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for i, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % i + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    out += b"".join(b"%010d 00000 n \n" % o for o in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)
    return bytes(out)


if __name__ == "__main__":
    with open(os.path.join(HERE, "glyph.svg"), "w") as f:
        f.write(svg(shapes(hair=32, shade=100)))
    # Hairlines would vanish at 16-32 px, so small sizes get a heavier pen.
    with open(os.path.join(HERE, "glyph-bold.svg"), "w") as f:
        f.write(svg(shapes(hair=62, shade=124)))
    with open(os.path.join(ASSETS, "MenuBarIcon.imageset/menubar.pdf"), "wb") as f:
        f.write(pdf(shapes(hair=54, shade=116)))
