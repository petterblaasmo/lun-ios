#!/usr/bin/env python3
"""Copies upstream Search iOS's open issues and pull requests into Lun iOS's
issues, once each.

    python3 scripts/upstream_issues.py            copy what isn't here yet
    python3 scripts/upstream_issues.py --dry-run  say what would be copied

Run by hand with `gh` signed in, and every hour by
.github/workflows/upstream-issues.yml. The same as the Mac's
(petterblaasmo/lun, scripts/upstream_issues.py), with pull requests as
well: a pull request upstream is a fork's branch, which can't be opened
here as one, so it comes in as an issue that names it, to be taken by hand
or not.

Each copy carries a marker naming its upstream number, so nothing is
copied twice, whatever state the copy is in now. Issues and pull requests
share upstream's numbers, so one marker each is enough. Numbers in
scripts/upstream-issues-skip.txt are never copied: what Lun iOS already
has, or chose not to take.

A copy is quiet upstream: @names are broken so nobody is notified, and
upstream's issues are named in code, not linked, so their pages get no
"mentioned this issue". Bare #numbers in the text are upstream's, not
Lun iOS's, so they are named the same way.
"""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

UPSTREAM = "driceroland/Search-iOS"
REPO = "petterblaasmo/lun-ios"
LABEL = "upstream"
PR_LABEL = "upstream-pr"
MARKER = re.compile(r"<!-- upstream-(?:issue|pr): driceroland/Search-iOS#(\d+) -->")
SKIP = Path(__file__).with_name("upstream-issues-skip.txt")
ZWSP = "&#8203;"


def gh(*args, stdin=None):
    out = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"gh {' '.join(args[:3])}: {out.stderr.strip()}")
    return out.stdout


def skipped():
    if not SKIP.exists():
        return set()
    numbers = set()
    for line in SKIP.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            numbers.add(int(line))
    return numbers


def copied():
    listed = json.loads(gh("issue", "list", "-R", REPO, "--label", LABEL, "--state", "all",
                           "--limit", "5000", "--json", "body"))
    return {int(m) for issue in listed for m in MARKER.findall(issue["body"] or "")}


def quiet_text(text):
    """Breaks @names and names upstream's issues in code, outside code."""
    text = re.sub(r"https://github\.com/driceroland/Search-iOS/(?:issues|pull)/(\d+)\S*",
                  lambda m: f"`{UPSTREAM}#{m.group(1)}`", text)
    text = re.sub(r"(?<![\w`])([\w.-]+/[\w.-]+#\d+)", r"`\1`", text)
    text = re.sub(r"(?<![\w&/`#])#(\d+)\b", lambda m: f"Search iOS #{ZWSP}{m.group(1)}", text)
    return re.sub(r"(?<![\w`])@(?=[A-Za-z0-9])", "@" + ZWSP, text)


def quiet(body):
    """Leaves fenced and inline code as it was written."""
    parts = re.split(r"(```.*?```|`[^`\n]*`)", body, flags=re.S)
    return "".join(p if p.startswith("`") else quiet_text(p) for p in parts)


def copy_body(item, pr):
    when = item["createdAt"][:10]
    who = item["author"]["login"] if item.get("author") else "someone"
    text = quiet(item["body"] or "").strip() or "_No description upstream._"
    if pr:
        return (f"<!-- upstream-pr: {UPSTREAM}#{item['number']} -->\n"
                f"> Pull request `{UPSTREAM}#{item['number']}`, opened by **{who}** on {when}: "
                f"+{item['additions']} −{item['deletions']} in {item['changedFiles']} files, "
                f"from `{item['headRefName']}`.\n\n"
                f"{text}\n")
    return (f"<!-- upstream-issue: {UPSTREAM}#{item['number']} -->\n"
            f"> Copied from `{UPSTREAM}#{item['number']}`, opened by **{who}** on {when}.\n\n"
            f"{text}\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    issues = json.loads(gh("issue", "list", "-R", UPSTREAM, "--state", "open", "--limit", "500",
                           "--json", "number,title,body,author,createdAt"))
    pulls = json.loads(gh("pr", "list", "-R", UPSTREAM, "--state", "open", "--limit", "500",
                          "--json", "number,title,body,author,createdAt,additions,deletions,changedFiles,headRefName"))
    have = copied() | skipped()
    new = sorted([(i, False) for i in issues] + [(p, True) for p in pulls], key=lambda x: x[0]["number"])
    new = [(item, pr) for item, pr in new if item["number"] not in have]
    if not new:
        print("nothing new upstream")
        return
    if not args.dry_run:
        gh("label", "create", LABEL, "-R", REPO, "--color", "C5DEF5",
           "--description", f"Copied from {UPSTREAM}", "--force")
        gh("label", "create", PR_LABEL, "-R", REPO, "--color", "D4C5F9",
           "--description", f"A pull request open on {UPSTREAM}", "--force")
    for item, pr in new:
        title = f"PR: {item['title']}" if pr else item["title"]
        kind = "pull request" if pr else "issue"
        if args.dry_run:
            print(f"would copy {kind} {UPSTREAM}#{item['number']}: {title}")
            continue
        labels = ["--label", LABEL] + (["--label", PR_LABEL] if pr else [])
        url = gh("issue", "create", "-R", REPO, "--title", title, *labels,
                 "--body-file", "-", stdin=copy_body(item, pr)).strip()
        print(f"copied {kind} {UPSTREAM}#{item['number']} → {url}")


if __name__ == "__main__":
    main()
