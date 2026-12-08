#!/usr/bin/env python3
"""Creates the demo's repositories: `ferry`, a small API with two weeks
of history, and `atlas-api`, a second project for another tab.

    seed.py <root>

Everything here is invented -- the people, the projects, the dates -- so a
screenshot shows nobody's work. Commits a coding agent co-wrote carry the
`Co-authored-by` trailer the agent would add, which is what the History
section colours them by.
"""

import os
import subprocess
import sys
import time

AUTHOR = ("Mara Ito", "mara@example.com")
SECOND = ("Dev Okafor", "dev@example.com")
CLAUDE = "Co-authored-by: Claude <noreply@anthropic.com>"
CODEX = "Co-authored-by: Codex <noreply@openai.com>"
# Each commit is placed hours after this, so the newest is a few hours old
# whenever the demo runs.
EPOCH = (int(time.time()) // 3600 - 272) * 3600


def git(repo, *args, env=None):
    subprocess.run(
        ["git", "-C", repo, "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
        check=True, stdout=subprocess.DEVNULL, env=env,
    )


def write(repo, path, text):
    full = os.path.join(repo, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


def commit(repo, hours, subject, files, who=AUTHOR, trailer=None, body=""):
    for path, text in files.items():
        write(repo, path, text)
    git(repo, "add", "-A")
    stamp = f"@{EPOCH + int(hours * 3600)} +0000"
    env = dict(os.environ, GIT_AUTHOR_NAME=who[0], GIT_AUTHOR_EMAIL=who[1], GIT_COMMITTER_NAME=who[0],
               GIT_COMMITTER_EMAIL=who[1], GIT_AUTHOR_DATE=stamp, GIT_COMMITTER_DATE=stamp)
    message = subject + (f"\n\n{body}" if body else "") + (f"\n\n{trailer}" if trailer else "")
    git(repo, "commit", "-q", "-m", message, env=env)


def lines(n, word):
    return "".join(f"  // {word} {i}\n" for i in range(n))


def ferry(root):
    repo = os.path.join(root, "ferry")
    os.makedirs(repo)
    git(repo, "init", "-q", "-b", "main")
    commit(repo, 0, "Start ferry: an API for short-lived share links", {
        "README.md": "# ferry\n\nShort-lived share links for files and notes.\n\n## Running\n\n"
                     "```sh\nnpm install\nnpm run dev\n```\n",
        "package.json": '{\n  "name": "ferry",\n  "version": "0.1.0",\n  "type": "module"\n}\n',
        "src/server.ts": "import { createServer } from 'node:http';\n\nexport function start(port = 8080) {\n"
                         "  return createServer(route).listen(port);\n}\n",
        ".gitignore": "node_modules\ndist\n",
    })
    commit(repo, 3, "Add the links table and its queries", {
        "src/db.ts": "export interface Link { id: string; expires: number; }\n" + lines(30, "query"),
        "src/routes/links.ts": "import { db } from '../db';\n" + lines(24, "route"),
    }, trailer=CLAUDE)
    commit(repo, 5, "Expire links on read", {
        "src/routes/links.ts": "import { db } from '../db';\n" + lines(30, "route"),
    })
    commit(repo, 26, "Add API keys", {
        "src/auth.ts": lines(40, "key"),
        "src/routes/keys.ts": lines(36, "keys"),
        "tests/keys.test.ts": lines(28, "test"),
    }, trailer=CLAUDE)
    commit(repo, 28, "Hash keys at rest", {"src/auth.ts": lines(46, "key")}, who=SECOND)
    commit(repo, 50, "Health check for the load balancer", {"src/routes/health.ts": lines(8, "health")})
    commit(repo, 53, "Log requests as JSON lines", {
        "src/log.ts": lines(22, "log"),
        "src/server.ts": "import { createServer } from 'node:http';\nimport { log } from './log';\n" + lines(12, "srv"),
    }, trailer=CODEX)
    commit(repo, 74, "Document the architecture", {
        "docs/architecture.md": "# Architecture\n\n" + "A request goes through auth, then routing.\n" * 12,
    })
    commit(repo, 77, "Release 0.2.0", {"package.json": '{\n  "name": "ferry",\n  "version": "0.2.0"\n}\n'})
    git(repo, "tag", "v0.2.0")

    # A branch for webhooks, merged back a day later.
    git(repo, "checkout", "-q", "-b", "webhooks")
    commit(repo, 98, "Send a webhook when a link is opened", {
        "src/webhooks.ts": lines(52, "hook"), "tests/webhooks.test.ts": lines(30, "test"),
    }, trailer=CLAUDE)
    commit(repo, 101, "Retry webhooks with backoff", {"src/webhooks.ts": lines(70, "hook")}, trailer=CLAUDE)
    git(repo, "checkout", "-q", "main")
    commit(repo, 99, "Fix a crash on an empty body", {"src/server.ts": "import { createServer } from 'node:http';\n"
                                                                       "import { log } from './log';\n" + lines(15, "srv")},
           who=SECOND)
    stamp = f"@{EPOCH + 122 * 3600} +0000"
    env = dict(os.environ, GIT_AUTHOR_NAME=AUTHOR[0], GIT_AUTHOR_EMAIL=AUTHOR[1], GIT_COMMITTER_NAME=AUTHOR[0],
               GIT_COMMITTER_EMAIL=AUTHOR[1], GIT_AUTHOR_DATE=stamp, GIT_COMMITTER_DATE=stamp)
    git(repo, "merge", "-q", "--no-ff", "webhooks", "-m", "Merge webhooks", env=env)

    commit(repo, 145, "Upload files straight to storage", {
        "src/storage.ts": lines(88, "store"), "src/routes/upload.ts": lines(40, "up"),
        "tests/upload.test.ts": lines(44, "test"),
    }, trailer=CLAUDE)
    commit(repo, 148, "Cap uploads at 50 MB", {"src/routes/upload.ts": lines(46, "up")})
    commit(repo, 170, "Move config to one file", {"src/config.ts": lines(26, "cfg")}, trailer=CODEX)
    commit(repo, 196, "Show remaining time on a link", {"src/routes/links.ts": lines(38, "route")}, trailer=CLAUDE)
    commit(repo, 220, "Release 0.3.0", {"package.json": '{\n  "name": "ferry",\n  "version": "0.3.0"\n}\n'})
    git(repo, "tag", "v0.3.0")
    commit(repo, 243, "Add an admin page for keys", {"src/routes/admin.ts": lines(60, "admin")}, trailer=CLAUDE)
    commit(repo, 246, "Tidy the README", {
        "README.md": "# ferry\n\nShort-lived share links for files and notes. A link works until it "
                     "expires or has been opened as often as it allows.\n\n## Running\n\n```sh\nnpm install\n"
                     "npm run dev\n```\n\n## API\n\n- `POST /links` makes a link\n- `GET /links/:id` opens one\n"
                     "- `DELETE /links/:id` revokes one\n",
    })
    commit(repo, 268, "Batch webhook deliveries", {"src/webhooks.ts": lines(84, "hook")}, who=SECOND, trailer=CODEX)
    return repo


def atlas(root):
    repo = os.path.join(root, "atlas-api")
    os.makedirs(repo)
    git(repo, "init", "-q", "-b", "main")
    commit(repo, 10, "Start atlas: tile server for the maps", {
        "README.md": "# atlas-api\n\nServes map tiles.\n", "main.go": "package main\n\nfunc main() {}\n",
        "db/schema.sql": "create table users (id bigint primary key);\n",
    }, who=SECOND)
    commit(repo, 60, "Cache tiles for a day", {"cache.go": "package main\n" + "// cache\n" * 30}, who=SECOND,
           trailer=CLAUDE)
    return repo


if __name__ == "__main__":
    root = sys.argv[1]
    for repo in (ferry(root), atlas(root)):
        print(repo)
