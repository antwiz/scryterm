"""Particle presets the cast shares, so every sprite's bursts feel alike.

Each returns a particle spec for `pixel.write`, given its colours. They are
starting points: a sprite passes overrides for its own direction or size.

- `sparkle`: twinkling stars thrown up and falling back, for work done.
- `confetti`: a fountain of squares that flutter as they fall.
- `hearts`: a few hearts floating up, swaying.
- `steam`, `smoke`: soft dots rising and curling apart.
- `dust`: a puff kicked up behind feet.
- `drizzle`: a short rain falling straight down, for a failure.
- `ripple`: a ring that grows from one point, for "look here".
- `bubbles`: hollow rings rising and wobbling.
- `embers`: hot squares spat forward, cooling as they go.
"""


def _spec(base, overrides):
    spec = dict(base)
    spec.update(overrides)
    return spec


def sparkle(colors, **o):
    return _spec({"color": colors, "count": 7, "life": (0.5, 1.0), "speed": (10, 24), "direction": 270,
                  "spread": 80, "gravity": 26, "size": (5, 1), "shape": "star"}, o)


def confetti(colors, **o):
    return _spec({"color": colors, "count": 14, "life": (0.9, 1.5), "speed": (16, 32), "direction": 270,
                  "spread": 65, "gravity": 44, "size": (2, 2), "jitter": 1, "sway": 2}, o)


def hearts(colors, **o):
    return _spec({"color": colors, "count": 3, "life": (1.1, 1.7), "speed": (5, 10), "direction": 270,
                  "spread": 30, "gravity": -3, "size": (5, 3), "shape": "heart", "sway": 2}, o)


def steam(colors, **o):
    return _spec({"color": colors, "count": 3, "life": (1.0, 1.7), "speed": (4, 8), "direction": 270,
                  "spread": 18, "gravity": -4, "size": (1, 3), "shape": "dot", "sway": 1.5}, o)


def smoke(colors, **o):
    return _spec({"color": colors, "count": 4, "life": (1.2, 2.0), "speed": (3, 7), "direction": 260,
                  "spread": 25, "gravity": -5, "size": (2, 5), "shape": "dot", "sway": 2}, o)


def dust(colors, **o):
    return _spec({"color": colors, "count": 5, "life": (0.3, 0.6), "speed": (6, 14), "direction": 200,
                  "spread": 30, "gravity": -4, "size": (3, 1), "shape": "dot", "behind": True, "jitter": 1}, o)


def drizzle(colors, **o):
    return _spec({"color": colors, "count": 7, "life": (0.5, 0.8), "speed": (10, 16), "direction": 90,
                  "spread": 6, "gravity": 30, "size": (1, 1), "jitter": 4}, o)


def ripple(colors, **o):
    return _spec({"color": colors, "count": 1, "life": (0.6, 0.6), "speed": (0, 0), "direction": 0,
                  "spread": 0, "size": (1, 11), "shape": "ring"}, o)


def bubbles(colors, **o):
    return _spec({"color": colors, "count": 3, "life": (0.9, 1.5), "speed": (5, 10), "direction": 270,
                  "spread": 25, "gravity": -3, "size": (2, 4), "shape": "ring", "sway": 1.5}, o)


def embers(colors, **o):
    return _spec({"color": colors, "count": 6, "life": (0.4, 0.9), "speed": (16, 34), "direction": 195,
                  "spread": 22, "gravity": -14, "size": (2, 1), "jitter": 1}, o)


def every(frames, name, x, y, step=1, start=0):
    """Throws `name` from (x, y) on every `step`th frame from `start`."""
    for i in range(start, len(frames), step):
        frames[i].emit(name, x, y)
