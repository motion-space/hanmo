"""Cuts the dishes out of the sheets they were pictured on.

    python design/desk-dishes/make.py

Each sheet in `source/` shows six dishes from above, two rows of three, on a pale ground with
the light from the upper left. A dish is found by its rim, pulled out to a true circle that
fills a square picture, and written into the app's asset catalog, where the inkstone's shader
(`ink_base_bake`) and `DishPicture` lay it under the ink, the water or the paste.

Needs numpy, scipy and Pillow.
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage, optimize

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / "apps/ios/Hanmo/Assets.xcassets/DeskDishes"
SIZE = 512
# Sheet, row, column -> the id the app knows it by (`Dish.presets`).
DISHES = {
    (1, 0, 0): "ivory", (1, 0, 1): "crackle", (1, 0, 2): "tenmoku",
    (1, 1, 0): "zisha", (1, 1, 1): "bluestone", (1, 1, 2): "bamboo",
    (2, 0, 0): "ru", (2, 0, 1): "persimmon", (2, 0, 2): "jun",
    (2, 1, 0): "longquan", (2, 1, 1): "hare", (2, 1, 2): "shino",
    (3, 0, 0): "jade", (3, 0, 1): "taohe", (3, 0, 2): "duanni",
    (3, 1, 0): "plum", (3, 1, 1): "landscape", (3, 1, 2): "goldfish",
    (4, 0, 0): "rouge", (4, 0, 1): "lemon", (4, 0, 2): "douqing",
    (4, 1, 0): "jilan", (4, 1, 1): "aubergine", (4, 1, 2): "langyao",
    (5, 0, 0): "oilspot", (5, 0, 1): "ge", (5, 0, 2): "peacock",
    (5, 1, 0): "peachbloom", (5, 1, 1): "leaf", (5, 1, 2): "snowflake",
    (6, 0, 0): "lotus", (6, 0, 1): "swallow", (6, 0, 2): "orchid",
    (6, 1, 0): "crane", (6, 1, 1): "kaki", (6, 1, 2): "sparrow",
    (7, 0, 0): "fret", (7, 0, 1): "ruyi", (7, 0, 2): "starry",
    (7, 1, 0): "petal", (7, 1, 1): "nacre", (7, 1, 2): "wheat",
}
# Where the rim could not be found: centre x, y and the half-widths across and down, in the
# sheet's pixels. 兔毫's rim is the colour of its shadow, and 天目's lies against one.
BY_HAND = {
    "hare": (761.7, 761.5, 224.7, 226.5),
    "tenmoku": (1279.6, 255.1, 225.4, 226.2),
}
# Pixels taken off the rim all round, so none of the ground comes with it.
INSET = 1.5
NA = 720
TH = np.arange(NA) * 2 * np.pi / NA


def polar(a, cx, cy, radii):
    x = cx + np.outer(np.cos(TH), radii)
    y = cy + np.outer(np.sin(TH), radii)
    return np.stack([ndimage.map_coordinates(a[..., c], [y, x], order=1, mode="nearest") for c in range(3)], -1)


def peaks(a, cx, cy, radii):
    """Where the picture changes sharply along each ray out of the centre."""
    p = ndimage.gaussian_filter1d(polar(a, cx, cy, radii), 4, axis=1)
    g = np.linalg.norm(np.gradient(p, axis=1), axis=2) * 4
    return [np.nonzero((gi[1:-1] >= gi[:-2]) & (gi[1:-1] > gi[2:]) & (gi[1:-1] > 2.2))[0] + 1 for gi in g]


def rim(a, cx, cy):
    """The dish's outline: centre, and how far out the rim is each way round."""
    rad = 222.0
    # The shadow falls to the lower right and has an edge of its own: the circle is found
    # from the other side, where the rim is the last edge going outward.
    lit = (np.degrees(TH) > 125) & (np.degrees(TH) < 325)
    radii = np.arange(185, 250, 0.25)
    for _ in range(3):
        found = peaks(a, cx, cy, radii)
        pts = np.array([(cx + radii[pk[-1]] * np.cos(t), cy + radii[pk[-1]] * np.sin(t))
                        for pk, t, ok in zip(found, TH, lit) if ok and len(pk)])
        fit = optimize.least_squares(lambda q: np.hypot(pts[:, 0] - q[0], pts[:, 1] - q[1]) - q[2],
                                     [cx, cy, rad], loss="cauchy", f_scale=1.0).x
        cx, cy, rad = map(float, fit)
    # Then all the way round, the edge nearest that circle: no dish is quite round.
    radii = np.arange(rad - 6, rad + 6, 0.25)
    d = np.zeros(NA)
    for i, pk in enumerate(peaks(a, cx, cy, radii)):
        if len(pk):
            d[i] = radii[pk[np.argmin(np.abs(radii[pk] - rad))]] - rad
    d[np.abs(d) > 4.5] = 0
    d = ndimage.gaussian_filter1d(ndimage.median_filter(d, 41, mode="wrap"), 10, mode="wrap")
    return cx, cy, rad + d


def oval(a, x0, y0):
    """The outline of a dish on the later sheets, which are some ten pixels taller than wide, as
    the oval that lies on an edge all the way round with nothing but smooth ground and shadow
    outside it. Looked for in the 512 pixel square at `x0`, `y0`."""
    a = a[y0:y0 + 512, x0:x0 + 512]
    g = np.sqrt(sum(ndimage.gaussian_gradient_magnitude(a[..., c], 0.9) ** 2 for c in range(3)))
    # A faint edge counts nearly as much as a strong one: a white rim is hardly off its ground.
    g = ndimage.gaussian_filter(g / (g + 4), 0.6)

    def ring(q, out):
        return ndimage.map_coordinates(g, [q[1] + (q[3] + out) * np.sin(TH), q[0] + (q[2] + out) * np.cos(TH)], order=1)

    def miss(q):
        # An edge further out means this is a line painted inside the rim.
        return (np.max([ring(q, out) for out in range(3, 9)], axis=0) - ring(q, 0)).mean()

    cx, cy, rx, ry = map(float, optimize.differential_evolution(
        miss, [(246, 257), (246, 261), (219, 227), (224, 232)], seed=1, popsize=20, maxiter=120, tol=1e-6).x)
    return x0 + cx, y0 + cy, ellipse(rx, ry)


def ellipse(rx, ry):
    return rx * ry / np.sqrt((ry * np.cos(TH)) ** 2 + (rx * np.sin(TH)) ** 2)


def cut(a, cx, cy, R):
    R = R - INSET
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    u, w = (xx + 0.5 - SIZE / 2) / (SIZE / 2), (yy + 0.5 - SIZE / 2) / (SIZE / 2)
    rr = np.hypot(u, w)
    th = np.arctan2(w, u) % (2 * np.pi)
    Rth = np.interp(th, np.arange(NA + 1) * 2 * np.pi / NA, np.append(R, R[0]))
    # Past the rim the picture keeps the rim's colour, so nothing else is blended in when the
    # app scales it down.
    k = np.minimum(rr, 0.992) / np.maximum(rr, 1e-6)
    sx, sy = cx + u * k * Rth, cy + w * k * Rth
    rgb = np.stack([ndimage.map_coordinates(a[..., c], [sy, sx], order=3, mode="nearest") for c in range(3)], -1)
    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB")


def paste():
    """印泥: the paste alone, out of the picture of the box it was rendered in (design/seal),
    to lie in whichever dish is chosen for it. Its edge is feathered: it meets the wall softly."""
    seals = HERE.parents[1] / "apps/ios/Hanmo/Seals"
    a = np.asarray(Image.open(seals / "paste-box.png").convert("RGB")).astype(np.float32)
    red = (a[..., 0] - a[..., 2] > 60) & (a[..., 0] > a[..., 1] * 1.5)
    ys, xs = np.nonzero(red)
    cx, cy = xs.mean() + 0.5, ys.mean() + 0.5
    rad = np.sqrt(red.sum() / np.pi) - 2.0
    n = 256
    yy, xx = np.mgrid[0:n, 0:n]
    u, w = (xx + 0.5 - n / 2) / (n / 2), (yy + 0.5 - n / 2) / (n / 2)
    rr = np.hypot(u, w)
    k = np.minimum(rr, 0.97) / np.maximum(rr, 1e-6)
    rgb = np.stack([ndimage.map_coordinates(a[..., c], [cy + w * k * rad, cx + u * k * rad], order=3, mode="nearest")
                    for c in range(3)], -1)
    alpha = np.clip((1 - rr) / 0.05, 0, 1)
    alpha = alpha * alpha * (3 - 2 * alpha)
    out = np.dstack([np.clip(rgb, 0, 255), alpha * 255]).astype(np.uint8)
    Image.fromarray(out, "RGBA").save(seals / "paste.png")
    print(f"paste: centre {cx:.1f}, {cy:.1f}, radius {rad:.1f}")


def main():
    paste()
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "Contents.json").write_text(json.dumps(
        {"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    sheets = {}
    for (sheet, row, col), name in DISHES.items():
        if sheet not in sheets:
            sheets[sheet] = np.asarray(Image.open(HERE / f"source/sheet-{sheet}.webp").convert("RGB")).astype(np.float32)
        a = sheets[sheet]
        if name in BY_HAND:
            cx, cy, rx, ry = BY_HAND[name]
            R = ellipse(rx, ry)
        elif sheet >= 4:
            cx, cy, R = oval(a, 512 * col, 512 * row)
        else:
            cx, cy, R = rim(a, 256.0 + 512 * col, 256.0 + 512 * row)
        folder = OUT / f"Dish-{name}.imageset"
        folder.mkdir(exist_ok=True)
        cut(a, cx, cy, R).save(folder / f"Dish-{name}.jpg", quality=93, subsampling=0)
        (folder / "Contents.json").write_text(json.dumps({
            "images": [{"filename": f"Dish-{name}.jpg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
        }, indent=2) + "\n")
        print(f"{name}: centre {cx:.1f}, {cy:.1f}, rim {R.min():.1f}…{R.max():.1f}")


if __name__ == "__main__":
    main()
