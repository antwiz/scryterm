#!/usr/bin/env python3
"""What each pane of the demo runs, chosen by its `SCRY_PANE_ID`.

    pane.py <root> [roles]

Set as the `command` setting, so no pane ever starts a real shell: a
prompt, a directory or a window title would show whoever took the shot.
Each pane reports a directory under <root> (OSC 7), and the agents report
their turns the way any agent's hooks would (OSC 7501, see
scripts/agents/scry-status), so every mark in the chrome is real.

roles, a comma-separated list giving pane 1's part, then pane 2's and so
on, defaults to:

tests     ferry's tests, watching: the user's own command, reported the
          way a shell with integration would (OSC 133), so as the tab's
          companion (scry --companion) it is a command the agent can read
agent     an agent adding rate limiting to ferry, writing files as it goes
          (second, so it is the split beside the tests, which has focus)
waiting   an agent in atlas-api, waiting on a permission
finished  an agent that finished in ferry
server    ferry's dev server
"""

import base64
import json
import os
import shutil
import subprocess
import sys
import termios
import time
import urllib.parse

ROOT = sys.argv[1]
PARTS = (sys.argv[2] if len(sys.argv) > 2 else "tests,agent,waiting,finished,server").split(",")
PANE = int(os.environ.get("SCRY_PANE_ID", "1"))

DIM, BOLD, RESET = "\033[2m", "\033[1m", "\033[0m"
GREEN, RED, YELLOW, BLUE, MAGENTA, CYAN = (f"\033[3{n}m" for n in (2, 1, 3, 4, 5, 6))


def out(text=""):
    sys.stdout.write(text + "\n")
    sys.stdout.flush()


def osc(body):
    sys.stdout.write(f"\033]{body}\033\\")
    sys.stdout.flush()


def directory(name):
    path = os.path.join(ROOT, name)
    os.chdir(path)
    osc(f"7;file://{path}")
    return path


def title(text):
    osc(f"2;{text}")


def report(state, app=None, kind=None, message=None, id=None, title=None):
    body = f"state={state}"
    if kind:
        body += f":kind={kind}"
    if id:
        body += f":id={id}"
    if app:
        body += f":app={app}"
    if title:
        body += ":title=" + base64.b64encode(title.encode()).decode()
    if message:
        body += ":msg=" + base64.b64encode(message.encode()).decode()
    osc(f"7501;{body}")


def write(path, text, append=False):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "a" if append else "w") as f:
        f.write(text)
    # Said, as an agent's hooks say it (docs/agents.md). Without it a write is
    # an agent's only while no other worked in the checkout, and one that has
    # just finished in the next tab counts: the first file lit in no one's
    # colour.
    ctl = shutil.which("scry-ctl")
    if ctl:
        try:
            subprocess.run([ctl, "wrote", "--", path], capture_output=True, timeout=5)
        except subprocess.TimeoutExpired:
            pass  # An app busy filming itself answers late.


def step(verb, path, stat=""):
    out(f"{MAGENTA}●{RESET} {BOLD}{verb}{RESET} {path}  {DIM}{stat}{RESET}")


def prompt(text):
    out(f"{DIM}>{RESET} {text}")
    out()


def read_companion():
    """The summary line of the user's tests, read from the companion."""
    ctl = shutil.which("scry-ctl")
    if not ctl:
        return None
    try:
        result = subprocess.run([ctl, "companion", "--last", "--json"], capture_output=True, text=True, timeout=5)
        commands = json.loads(result.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    output = (commands[-1].get("output") or "") if commands else ""
    lines = [line.strip() for line in output.splitlines() if "passed" in line]
    return " ".join(lines[-1].replace("Tests", "").split()) if lines else None


def spin_forever(task):
    frames = "◐◑"
    i = 0
    while True:
        title(f"{frames[i % 2]} {task}")
        i += 1
        time.sleep(0.6)


def rest():
    while True:
        time.sleep(60)


def working_agent():
    repo = directory("ferry")
    task = "Add rate limiting"
    title(f"◐ {task}")
    report("working", "claude-code")
    prompt("Add per-key rate limiting to the API, with tests and a note in the README.")
    # Broken by hand to fit the split, which would cut a word in two.
    out("I'll add a token bucket per key,")
    out("apply it before routing, then test")
    out("it and document the limits.")
    out()
    time.sleep(1.5)
    step("Read", "src/server.ts")
    step("Read", "src/auth.ts")
    # Two subagents, as the agent's subagent hooks report them.
    report("working", id="agents/a1", title="Explore")
    out(f"{MAGENTA}●{RESET} {BOLD}Task{RESET} Explore {DIM}find auth callers{RESET}")
    time.sleep(0.5)
    report("working", id="agents/b2", title="Plan")
    out(f"{MAGENTA}●{RESET} {BOLD}Task{RESET} Plan {DIM}place the bucket{RESET}")
    time.sleep(1.5)
    write(f"{repo}/src/limiter.ts", "export class TokenBucket {\n" + "  // refill\n" * 60 + "}\n")
    step("Write", "src/limiter.ts", "+62")
    time.sleep(1.5)
    write(f"{repo}/src/server.ts", "import { limit } from './limiter';\n" + "  // limited\n" * 8, append=True)
    step("Edit", "src/server.ts", "+9 −2")
    time.sleep(1.5)
    write(f"{repo}/tests/limiter.test.ts", "describe('TokenBucket', () => {\n" + "  // case\n" * 46 + "});\n")
    step("Write", "tests/limiter.test.ts", "+48")
    if "tests" in PARTS:
        # The tests run in the user's companion pane, and the agent reads
        # them there for real, so the companion's mark lights as it does.
        out(f"{MAGENTA}●{RESET} {BOLD}Bash{RESET} scry-ctl companion --last")
        passed = read_companion()
        out(f"  {GREEN}✓{RESET} {passed or '31 passed'} {DIM}in your watcher{RESET}")
    else:
        out(f"  {DIM}npm test{RESET}")
        out(f"  {GREEN}✓{RESET} 31 passed {DIM}(1.8s){RESET}")
    time.sleep(1.5)
    write(f"{repo}/README.md", (
        "\n## Rate limits\n\nEach API key gets **60 requests a minute**, refilled continuously. A request "
        "over the limit gets `429 Too Many Requests` and a `Retry-After` header saying when to try again.\n\n"
        "- Limits are per key, not per address\n- Admin keys are not limited\n"
        "- Change the rate with `FERRY_RATE` in the config\n"), append=True)
    step("Edit", "README.md", "+9")
    time.sleep(1.2)
    write(f"{repo}/docs/rate-limits.md", "# Rate limits\n\n" + "How the bucket refills.\n" * 20)
    out(f"{MAGENTA}◐{RESET} {BOLD}Write{RESET} docs/rate-limits.md {DIM}…{RESET}")
    spin_forever(task)


def tests():
    directory("ferry")
    command = "npm test -- --watch"
    title(command)
    # A prompt, where input starts, and the command, as zsh's integration
    # reports them.
    osc("133;A")
    sys.stdout.write(f"{DIM}$ {RESET}")
    sys.stdout.flush()
    osc("133;B")
    # Typed once the pane is a companion (scry --companion makes it one
    # just after the split): it keeps only commands run from then on.
    time.sleep(1.6)
    out(command)
    osc("133;C;cmdline_url=" + urllib.parse.quote(command))
    out()
    for name, ms in [("keys", 41), ("links", 63), ("upload", 118), ("webhooks", 92), ("health", 6)]:
        out(f" {GREEN}✓{RESET} tests/{name}.test.ts {DIM}({ms}ms){RESET}")
    out()
    out(f" {BOLD}Tests{RESET}  {GREEN}31 passed{RESET} (31)")
    out(f" {DIM}Watching for changes…{RESET}")
    rest()


def waiting_agent():
    directory("atlas-api")
    title("✳ Migrate the users table")
    prompt("Add an email column to users and backfill it from the accounts service.")
    step("Write", "db/migrations/0004_users_email.sql", "+14")
    step("Edit", "users.go", "+22 −3")
    out()
    out(f"{YELLOW}Run this command?{RESET}")
    out(f"  {BOLD}psql $DEV_DATABASE -f db/migrations/0004_users_email.sql{RESET}")
    out(f"  {DIM}1. Yes   2. Yes, and don't ask again   3. No{RESET}")
    report("blocked", "claude-code", kind="permission", message="Run the migration on the dev database?")
    rest()


def finished_agent():
    directory("ferry")
    title("ferry")
    prompt("Why do webhook retries sometimes fire twice?")
    out("Two workers can claim the same delivery: the claim is a read and then a write.")
    out("I made it one `UPDATE … RETURNING`, so only one worker gets each delivery,")
    out("and added a test that runs two workers against the same queue.")
    out()
    step("Edit", "src/webhooks.ts", "+6 −4")
    step("Write", "tests/webhooks.race.test.ts", "+38")
    report("done", "codex")
    rest()


def dev_server():
    directory("ferry")
    title("npm run dev")
    out(f"{DIM}$ npm run dev{RESET}")
    out()
    out(f"  {GREEN}ferry{RESET} listening on {CYAN}http://localhost:8080{RESET}")
    for line in ["GET /health 200 2ms", "POST /links 201 14ms", "GET /links/k3v9 200 6ms",
                 "GET /links/k3v9 410 3ms", "POST /upload 201 212ms"]:
        out(f"  {DIM}{line}{RESET}")
    rest()


ROLES = {"tests": tests, "agent": working_agent, "waiting": waiting_agent, "finished": finished_agent,
         "server": dev_server}

def ignore_keys():
    """The demo's window has the keyboard while it is up; what someone types
    then is not part of the show."""
    try:
        mode = termios.tcgetattr(0)
        mode[3] &= ~termios.ECHO
        termios.tcsetattr(0, termios.TCSANOW, mode)
        # And what was typed before this could stop it.
        sys.stdout.write("\r\033[2K")
    except termios.error:
        pass


if __name__ == "__main__":
    ignore_keys()
    part = PARTS[PANE - 1] if 0 < PANE <= len(PARTS) else ""
    try:
        ROLES.get(part, rest)()
    except KeyboardInterrupt:
        pass
