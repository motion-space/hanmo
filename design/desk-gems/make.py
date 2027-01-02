"""Makes the nanmu, the white jade and the gemstones of the desk and the tray.

    python design/desk-gems/make.py [folder]

Their sources are beside this script (see README.md). Each has its broad unevenness of light
taken out, is made to meet itself at its edges, is graded, and is written into the app's asset
catalog with its swatch. With a folder, they are only written there, two tiles by two, for a look.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / "apps/ios/Hanmo/Assets.xcassets/DeskSurfaces"
SIZE = 2048
# How wide one tile lies in the app, in points (`DeskMaterial.pictureTile`), and the corner of
# it a swatch shows, in points.
TILE = 900
SWATCH = (136, 102)
GREY = np.array([0.3, 0.59, 0.11], np.float32)

# name -> (picture in the catalog; how much of the broad light is evened out; contrast, and
# saturation, as shares of the source's own; the colour it comes to over all, or None for its
# own; how many points' worth of it a swatch's point shows, and from where).
STONES = {
    "nanmu": ("Desk-nanmu", 0.8, 1.45, 1.08, (0.640, 0.462, 0.205), 1.0, (0, 0)),
    "white": ("Jade-white", 0.5, 1.9, 0.8, (0.880, 0.895, 0.895), 2.4, (300, 300)),
    "cinnabar": ("Gem-cinnabar", 0.5, 0.85, 0.92, (0.625, 0.105, 0.075), 2.4, (300, 300)),
    "turquoise": ("Gem-turquoise", 0.6, 0.95, 0.9, (0.400, 0.665, 0.690), 2.4, (100, 300)),
    "beeswax": ("Gem-beeswax", 0.5, 1.0, 1.0, None, 2.4, (300, 300)),
}


def blur(a, s):
    """Gaussian, the picture mirrored past its edges."""
    pad = min(int(3 * s) + 1, min(a.shape[:2]) - 1)
    b = np.pad(a, ((pad, pad), (pad, pad), (0, 0)), "reflect")
    fy, fx = np.fft.fftfreq(b.shape[0])[:, None], np.fft.rfftfreq(b.shape[1])[None]
    soft = np.exp(-2 * np.pi ** 2 * s * s * (fx ** 2 + fy ** 2))[..., None]
    b = np.fft.irfft2(np.fft.rfft2(b, axes=(0, 1)) * soft, b.shape[:2], axes=(0, 1))
    return b[pad:-pad, pad:-pad].astype(np.float32)


def cut(err):
    """From top to bottom of `err`, the line of least error: 1 on its right, 0 on its left."""
    h, w = err.shape
    cost = err.copy()
    for i in range(1, h):
        up = np.pad(cost[i - 1], 1, constant_values=np.inf)
        cost[i] += np.minimum(np.minimum(up[:-2], up[1:-1]), up[2:])
    keep = np.zeros((h, w), np.float32)
    at = int(cost[-1].argmin())
    for i in range(h - 1, -1, -1):
        keep[i, at:] = 1
        if i:
            lo = max(at - 1, 0)
            at = lo + int(cost[i - 1, lo:at + 2].argmin())
    return keep


def ground(a, s):
    """How the stone itself is coloured from place to place, its dark matrix left out: that
    would else come through as a smudge where one edge goes over to the other."""
    g = (a @ GREY)[..., None]
    w = np.where(g > np.median(g) - 1.2 * g.std(), 1, 1e-3).astype(np.float32)
    return blur(a * w, s) / np.maximum(blur(w, s), 1e-3)


def drift(left, right, most=70):
    """For each row of `left`, how many rows further down `right` has the same grain: a smooth
    line, by least error."""
    def profile(strip):
        v = blur((strip @ GREY)[..., None], 2.0)[..., 0].mean(1)
        wide = np.convolve(np.pad(v, 40, "reflect"), np.ones(81) / 81, "valid")
        v = v - wide
        return v / v.std()
    l, r = profile(left), profile(right)
    n, offsets = len(l), np.arange(-most, most + 1)
    err = np.stack([(l - r[np.clip(np.arange(n) + o, 0, n - 1)]) ** 2 for o in offsets], 1)
    # The same at the top as at the bottom, where the picture will meet itself: none.
    err += np.where(np.minimum(np.arange(n), n - 1 - np.arange(n))[:, None] < np.abs(offsets)[None] * 3, 1e3, 0)
    cost, back = err.copy(), np.zeros(err.shape, int)
    for i in range(1, n):
        up = np.pad(cost[i - 1], 1, constant_values=np.inf)
        ways = np.stack([up[:-2] + 0.9, up[1:-1], up[2:] + 0.9])
        back[i] = ways.argmin(0) - 1
        cost[i] += ways.min(0)
    d, at = np.zeros(n), int(cost[-1].argmin())
    for i in range(n - 1, -1, -1):
        d[i] = offsets[at]
        at = int(np.clip(at + back[i, at], 0, 2 * most))
    return np.convolve(np.pad(d, 8, "edge"), np.ones(17) / 17, "valid").astype(np.float32)


def rows(a, y):
    """`a` read at the rows `y`, one for each of its points."""
    y = y.clip(0, a.shape[0] - 1.001)
    i, x = y.astype(int), np.arange(a.shape[1])[None]
    t = (y - i)[..., None]
    return a[i, x] * (1 - t) + a[i + 1, x] * t


def meet(a, over, grain=False):
    """Its right edge laid over its left: what is broad goes over gradually, what is fine along
    the line where the two differ least. Along the grain of a wood the lines of the one are
    first led to those of the other."""
    w = a.shape[1]
    t = np.linspace(0, 1, over, dtype=np.float32)
    t = (t * t * (3 - 2 * t))[None, :, None]
    left, right = a[:, :over], a[:, w - over:]
    out = a[:, :w - over].copy()
    if grain:
        d = drift(left[:, over // 3:over * 2 // 3], right[:, over // 3:over * 2 // 3])[:, None]
        y = np.arange(a.shape[0], dtype=np.float32)[:, None]
        left, right = rows(left, y - d * (1 - t[..., 0])), rows(right, y + d * t[..., 0])
        mean = a.mean((0, 1))
        # What the mixing takes from the contrast is given back, in part: the lines do agree.
        out[:, :over] = mean + ((left - mean) * t + (right - mean) * (1 - t)) / (t ** 2 + (1 - t) ** 2) ** 0.25
        return out
    low = ground(a, 60)
    fine = a - low
    err = ((left - right) ** 2).sum(2)
    # Away from the strip's own edges, where the cut would show as a straight line.
    err = err + 0.02 * np.abs(np.linspace(-1, 1, over, dtype=np.float32))[None] ** 6
    k = blur(cut(err)[..., None], 2.5)
    out[:, :over] = (low[:, :over] * t + low[:, w - over:] * (1 - t)) + (fine[:, :over] * k + fine[:, w - over:] * (1 - k))
    return out


# 蜜蜡: honey, butter and cream, by how pale the source is. Graded by one colour over all, its
# cream turned pink.
HONEY = np.array([(0.740, 0.490, 0.120), (0.855, 0.665, 0.270), (0.925, 0.805, 0.485)], np.float32)


def stone(name):
    _, even, contrast, saturation, colour, *_ = STONES[name]
    a = np.asarray(Image.open(HERE / f"source/{name}.png").convert("RGB"), np.float32) / 255
    # The camera's fall-off, and patches so broad that they would show as the tile repeats.
    light = blur((a @ GREY)[..., None], a.shape[0] / 5)
    a = a * (1 + even * (light.mean() / light - 1))
    over = a.shape[1] // 6
    if name == "beeswax":
        # A speck like a bird and its hair, which would be found again in every tile: the stone
        # beside it is laid over them.
        y, x = np.mgrid[:a.shape[0], :a.shape[1]]
        far = np.hypot((x - 838) / 75, (y - 905) / 90)
        over_it = (np.clip((1 - far) / 0.35, 0, 1))[..., None].astype(np.float32)
        low = ground(a, 30)
        a = a * (1 - over_it) + (low + np.roll(a - low, (-40, 190), (0, 1))) * over_it
    a = meet(a, over, grain=name == "nanmu")
    a = meet(a.transpose(1, 0, 2), over).transpose(1, 0, 2)
    if name == "beeswax":
        g = a @ GREY
        lo, hi = np.percentile(g, (0.5, 99.5))
        u = ((g - lo) / (hi - lo)).clip(0, 1)[..., None]
        a = np.where(u < 0.5, HONEY[0] + (HONEY[1] - HONEY[0]) * u * 2, HONEY[1] + (HONEY[2] - HONEY[1]) * (u * 2 - 1))
    mean = a.mean((0, 1))
    a = mean + (a - mean) * contrast
    grey = (a @ GREY)[..., None]
    a = grey + (a - grey) * saturation
    if colour:
        a = a * (np.array(colour, np.float32) / a.mean((0, 1)))
    return Image.fromarray((a.clip(0, 1) * 255 + 0.5).astype(np.uint8)).resize((SIZE, SIZE), Image.LANCZOS)


def write(im, name, quality):
    dest = OUT / f"{name}.imageset"
    dest.mkdir(parents=True, exist_ok=True)
    im.save(dest / f"{name}.jpg", quality=quality, optimize=True)
    (dest / "Contents.json").write_text(json.dumps({
        "images": [{"filename": f"{name}.jpg", "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n")


def main(look=None):
    for name, (picture, *_, shows, (x, y)) in STONES.items():
        im = stone(name)
        print(name, "mean", [round(float(v), 3) for v in np.asarray(im, np.float64).reshape(-1, 3).mean(0) / 255])
        if look:
            Path(look).mkdir(parents=True, exist_ok=True)
            four = Image.new("RGB", (1400, 1400))
            for i in range(4):
                four.paste(im.resize((700, 700), Image.LANCZOS), (i % 2 * 700, i // 2 * 700))
            four.save(Path(look) / f"{name}.jpg", quality=92)
            continue
        write(im, picture, 86)
        w, h = (round(v * SIZE / TILE * shows) for v in SWATCH)
        write(im.crop((x, y, x + w, y + h)).resize((SWATCH[0] * 3, SWATCH[1] * 3), Image.LANCZOS), f"{picture}-swatch", 88)


if __name__ == "__main__":
    main(*sys.argv[1:])
