#!/usr/bin/env python3
"""Cuts the intro video from the films video.sh took.

    video.py <films-dir> <card> <site-public> <out.mp4>

Writes out.mp4, and its poster beside it as a WebP of the same name.

The story is here: the scenes in order, how much of each film is used,
and what the caption says while it runs. The films' flags are in
video.sh, under the same names.

Each scene is the film, framed like the website's screenshots, on the
page's colour, with its caption above; scenes dip through the page colour
from one to the next. The words are drawn by card.swift in the website's
own fonts.
"""

import os
import subprocess
import sys
import tempfile

FILMS, CARD, SITE, OUT = sys.argv[1:5]
FPS = 30
PAGE = "0x16151d"
EDGE = "0x3a3748"  # the screenshots' frame, --line-2
# Where the film sits, below the caption band: centred in this box.
BOX_TOP, BOX_W, BOX_H = 200, 1752, 836
DIP = 0.4  # seconds of fade through the page colour between scenes

# (film, start in the film, seconds used, [(from, to, eyebrow, headline)])
# Times are within the scene. A film starts at the moment its capture
# began; the window's at launch, so the agent's first writes are in it.
TITLE = ("Scry", "A macOS terminal for coding agents", "See what your agents are doing, without reading it all.")
SCENES = [
    # From once the tabs are open. The agent reads the companion about 6 s
    # into the film, and its mark lights: the second caption is in by then.
    ("window", 1.9, 10.0, [
        (0.0, 3.8, "Where it writes", "Each file lights in the agent's colour as it changes."),
        (3.8, 10.0, "Your terminal, beside it", "You run the tests; the agent reads them from your companion pane."),
    ]),
    ("activity", 0.2, 4.2, [
        (0.0, 4.2, "Who needs you", "One mark per tab: working, waiting on you, done."),
    ]),
    ("dashboard", 0.2, 4.2, [
        (0.0, 4.2, "What it has done", "The history as a skyline; the changes mapped by size."),
    ]),
    ("editor", 0.2, 4.2, [
        (0.0, 4.2, "Read it where it landed", "Files open beside the agent, with the change marked."),
    ]),
]
END = ("Scry", "Any agent, in a real terminal", "In beta, for macOS.")
# The poster, shown until the video plays: the window, a moment after the
# agent read the companion, with its caption.
POSTER_AT = 8.6


def run(*args):
    subprocess.run(args, check=True)


def card(path, kind, *words):
    run(CARD, os.path.join(SITE, "fonts"), os.path.join(SITE, "icon.png"), path, kind, *words)


ENCODE = ["-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-r", str(FPS)]


def fades(seconds):
    return (f"fade=in:st=0:d={DIP}:color={PAGE},"
            f"fade=out:st={seconds - DIP:.3f}:d={DIP}:color={PAGE}")


def title_clip(work, name, words, seconds=3.2):
    png = os.path.join(work, f"{name}.png")
    card(png, "title", *words)
    clip = os.path.join(work, f"{name}.mp4")
    run("ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-loop", "1", "-framerate", str(FPS),
        "-t", str(seconds), "-i", png, "-vf", fades(seconds), *ENCODE, clip)
    return clip


def scene_clip(work, index, film, start, seconds, captions):
    inputs = ["-f", "lavfi", "-i", f"color=c={PAGE}:s=1920x1080:r={FPS}:d={seconds}",
              "-f", "concat", "-safe", "0", "-i", os.path.join(FILMS, film, "frames.ffconcat")]
    graph = [
        f"[1:v]fps={FPS},trim=start={start}:duration={seconds},setpts=PTS-STARTPTS,"
        f"scale={BOX_W - 8}:{BOX_H - 8}:force_original_aspect_ratio=decrease:flags=lanczos,"
        f"pad=iw+8:ih+8:4:4:color={EDGE}[film]",
        f"[0:v][film]overlay=x=(W-w)/2:y={BOX_TOP}+({BOX_H}-h)/2[s0]",
    ]
    for n, (begin, end, eyebrow, headline) in enumerate(captions):
        png = os.path.join(work, f"caption-{index}-{n}.png")
        card(png, "caption", eyebrow, headline)
        inputs += ["-loop", "1", "-framerate", str(FPS), "-t", str(seconds), "-i", png]
        # A caption that starts or ends with the scene leaves that to the
        # scene's own fade; one that hands over to the next crossfades.
        fade = ["format=rgba"]
        if begin > 0:
            fade.append(f"fade=in:st={begin}:d=0.35:alpha=1")
        if end < seconds:
            fade.append(f"fade=out:st={end - 0.35:.3f}:d=0.35:alpha=1")
        graph.append(f"[{n + 2}:v]{','.join(fade)}[c{n}]")
        graph.append(f"[s{n}][c{n}]overlay=0:0:shortest=1[s{n + 1}]")
    graph.append(f"[s{len(captions)}]{fades(seconds)}[out]")
    clip = os.path.join(work, f"scene-{index}.mp4")
    run("ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *inputs,
        "-filter_complex", ";".join(graph), "-map", "[out]", "-t", str(seconds), *ENCODE, clip)
    return clip


def main():
    with tempfile.TemporaryDirectory() as work:
        clips = [title_clip(work, "title", TITLE)]
        for index, (film, start, seconds, captions) in enumerate(SCENES):
            clips.append(scene_clip(work, index, film, start, seconds, captions))
        clips.append(title_clip(work, "end", END))
        listing = os.path.join(work, "clips.txt")
        with open(listing, "w") as f:
            f.writelines(f"file '{clip}'\n" for clip in clips)
        # Every clip is encoded alike, so they join without encoding again;
        # faststart lets a browser play it before it has all of it.
        run("ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0",
            "-i", listing, "-c", "copy", "-movflags", "+faststart", OUT)
        still = os.path.join(work, "poster.png")
        run("ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-ss", str(POSTER_AT), "-i", OUT,
            "-frames:v", "1", still)
        poster = os.path.splitext(OUT)[0] + ".webp"
        run("cwebp", "-quiet", "-q", "86", "-m", "6", still, "-o", poster)
    print(f"wrote {OUT} and {poster}")


if __name__ == "__main__":
    main()
