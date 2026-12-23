#!/usr/bin/python3
"""Replays real programs' output, keeping unchanged rows and building every row.

    scripts/bench-replay.py            what each costs, by program, size and theme
    scripts/bench-replay.py --check    draw every frame both ways, compare the pixels

    --recordings DIR   reuse a folder of recordings, or keep them in a new one
    --json FILE        write every number

The programs run on a tty of each size and are recorded as they go, with the
time each piece of output arrived. Recordings can show what this Mac is
running (`top` does), so they go to a temporary folder unless told otherwise.

`agent`, `log` and `redraw` are written here, not recorded from a real
program: `agent` rewrites its last lines ten times a second and streams text
above them, which is how a coding agent's interface draws.
"""
import argparse
import base64
import concurrent.futures
import fcntl
import json
import os
import pathlib
import pty
import select
import struct
import subprocess
import sys
import tempfile
import termios
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
BENCH = ROOT / ".build/arm64-apple-macosx/release/ttybench"
SIZES = [(80, 24), (150, 44), (300, 80)]
THEMES = {"plain": "benchmarks/render.css", "scry": "themes/scry.css", "cyberpunk": "themes/cyberpunk.css"}
SOURCE = "Sources/TTYRender/TerminalRenderer.swift"
SELF = ["/usr/bin/python3", str(pathlib.Path(__file__).resolve()), "--play"]


def typed(text, each=0.08):
    return [(each, character) for character in text]


# What to run, and what to type into it: (seconds to wait, keys).
PROGRAMS = {
    "shell": (["/bin/zsh", "-f"], [
        (0.3, ""), *typed("ls -la /usr/bin | head -30\r"), (0.5, ""),
        *typed("echo the quick brown fox jumps over the lazy dog\r"), (0.5, ""), *typed("git status -sb\r")]),
    "vim-edit": (["/usr/bin/vim", "-u", "NONE", "-N", "-n", "-R", "+syntax on", "+set nu ruler", "+300", SOURCE], [
        (0.5, ""), *typed("Olet answer = compute(columns, rows) // why\r"), *typed("return answer\x1b"),
        *[(0.05, "j")] * 25, (0.3, ":q!\r")]),
    "vim-scroll": (["/usr/bin/vim", "-u", "NONE", "-N", "-n", "-R", "+syntax on", "+set nu ruler", SOURCE], [
        (0.5, ""), *[(0.03, "\x05")] * 80, *[(0.2, "\x04")] * 10, (0.3, ":q!\r")]),
    "less": (["/usr/bin/less", SOURCE], [
        (0.3, ""), *[(0.05, "j")] * 40, *[(0.25, " ")] * 8, *typed("/func\r"), *[(0.2, "n")] * 8, (0.2, "q")]),
    "top": (["/usr/bin/top", "-s", "1"], [(6, "q")]),
    "git-log": (["/bin/sh", "-c", "git --no-pager log --stat --color=always -n 60"], []),
    "agent": ([*SELF, "agent"], []),
    "log": ([*SELF, "log"], []),
    "redraw": ([*SELF, "redraw"], []),
}


def play(name):
    """The programs written here, sized by their tty."""
    rows, columns = struct.unpack("HHHH", fcntl.ioctl(1, termios.TIOCGWINSZ, b"\0" * 8))[:2]

    def out(text, wait):
        sys.stdout.write(text)
        sys.stdout.flush()
        time.sleep(wait)

    words = "the parser reads each row once and keeps what has not changed since the last frame".split()
    if name == "log":
        for n in range(240):
            out(f"\x1b[32m[{n}/240]\x1b[0m Compiling \x1b[1mModule{n % 9}\x1b[0m File{n}.swift\n", 1 / 60)
    elif name == "redraw":
        for n in range(120):
            out("".join(f"\x1b[{r + 1};1H" + "".join(
                f"\x1b[38;5;{16 + (r + c + n) % 216}m{chr(33 + (r * 7 + c + n) % 90)}"
                for c in range(columns)) for r in range(rows)), 1 / 30)
    elif name == "agent":
        for n in range(rows):
            out(f"\x1b[2m{n:4}\x1b[0m  " + " ".join(words[n % 5:]) + "\r\n", 0)
        box = 6
        text, drawn = "", False
        for n in range(200):
            up = f"\x1b[{box}A" if drawn else ""
            text += words[n % len(words)] + " "
            done = ""
            if len(text) > min(columns, 100) - 12:
                done, text = "\x1b[2K" + text + "\r\n", ""
            lines = [text, f"\x1b[38;5;208m{'·✢✳✶✻✽'[n // 2 % 6]} Working… ({n // 20}s)\x1b[0m",
                     "─" * columns, "> ", "─" * columns, "\x1b[2m? for shortcuts\x1b[0m"]
            out(up + "\r" + done + "".join(f"\x1b[2K{l}\r\n" for l in lines), 0.05)
            drawn = True


def record(name, columns, rows, path):
    command, keys = PROGRAMS[name]
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(ROOT)
        time.sleep(0.2)  # until the size is set
        os.execve(command[0], command, {
            "TERM": "xterm-256color", "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": str(path.parent), "LESSHISTFILE": "-", "GIT_CONFIG_NOSYSTEM": "1"})
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
    start = time.monotonic()
    times, chunks, due = [], [], start + 0.2
    keys = list(keys)
    if keys:
        due += keys[0][0]
    ending = None
    while time.monotonic() < start + 30:
        now = time.monotonic()
        while keys and now >= due:
            os.write(fd, keys.pop(0)[1].encode())
            if keys:
                due = now + keys[0][0]
            elif command[0] == "/bin/zsh":
                ending = now + 0.7
        if ending and now > ending:
            os.write(fd, b"\x04")
            ending = None
        if select.select([fd], [], [], 0.005)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            times.append(time.monotonic() - start)
            chunks.append(base64.b64encode(data).decode())
    try:
        os.kill(pid, 9)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    first = times[0] if times else 0
    path.write_text(json.dumps({"columns": columns, "rows": rows, "times": [t - first for t in times],
                                "chunks": chunks}))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--play", help=argparse.SUPPRESS)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--recordings")
    parser.add_argument("--json")
    options = parser.parse_args()
    if options.play:
        return play(options.play)

    clean = {k: v for k, v in os.environ.items() if k not in ("SDKROOT", "CPATH", "LIBRARY_PATH", "MANPATH")}
    subprocess.run(["swift", "build", "-c", "release", "--product", "ttybench"], cwd=ROOT, check=True,
                   stdout=subprocess.DEVNULL, env=clean)
    with tempfile.TemporaryDirectory() as temporary:
        folder = pathlib.Path(options.recordings or temporary)
        folder.mkdir(parents=True, exist_ok=True)
        jobs = [(n, c, r, folder / f"{n}-{c}x{r}.json") for n in PROGRAMS for c, r in SIZES]
        missing = [job for job in jobs if not job[3].exists()]
        # Recording waits on programs far more than it works. Processes, not
        # threads: a thread must not fork a tty.
        with concurrent.futures.ProcessPoolExecutor(9) as pool:
            list(pool.map(record, *zip(*missing))) if missing else None

        def bench(job, theme):
            done = subprocess.run([str(BENCH), "--theme", THEMES[theme], "--replay", str(job[3]),
                                   *(["--check"] if options.check else [])], cwd=ROOT, capture_output=True, text=True)
            if done.returncode:
                sys.exit(f"{job[3].name} in {theme}: {done.stderr}")
            return {"program": job[0], "size": f"{job[1]}x{job[2]}", "theme": theme, **json.loads(done.stdout)}

        # Every size in the default theme, and every theme at the middle size.
        runs = [(job, theme) for theme in THEMES for job in jobs if theme == "scry" or job[1] == 150]
        if options.check:
            with concurrent.futures.ThreadPoolExecutor(3) as pool:
                results = list(pool.map(lambda run: bench(*run), runs))
        else:
            # One at a time: what is timed must have the machine to itself.
            results = [bench(*run) for run in runs]
    if options.json:
        json.dump(results, open(options.json, "w"), indent=1)
    if options.check:
        wrong = [r for r in results if r["differing"]]
        print(f"{sum(r['frames'] for r in results)} frames compared, {sum(r['differing'] for r in results)} differ")
        for r in wrong:
            print(f"  {r['program']} {r['size']} {r['theme']}: {r['differing']} of {r['frames']},"
                  f" by up to {r['furthest']} of 255 in at most {r['pixels']} of {4 * r['of']} values")
        return sys.exit(1 if any(r["furthest"] > 1 for r in wrong) else 0)
    print("Building a frame, averaged over each recording. M = million instructions.\n")
    print(f"{'theme':10}{'program':11}{'size':8}{'frames':>7}{'rows':>7}{'every row':>11}{'kept':>8}{'saves':>8}"
          f"{'whole update':>14}")
    for r in results:
        whole, kept = r["whole"], r["kept"]
        print(f"{r['theme']:10}{r['program']:11}{r['size']:8}{r['frames']:7}{kept['rows'] / r['rows']:7.0%}"
              f"{whole['build'] / 1e6:10.2f}M{kept['build'] / 1e6:7.2f}M{1 - kept['build'] / whole['build']:8.1%}"
              f"{1 - kept['all'] / whole['all']:14.1%}")


if __name__ == "__main__":
    main()
