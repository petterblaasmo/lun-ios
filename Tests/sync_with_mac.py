#!/usr/bin/env python3
"""The iPhone's bookmark sync against a real Mac's, over a folder standing
for iCloud. CloudKit is never reached and nobody's iCloud is touched.

    LUN_SIM=<simulator> python3 Tests/sync_with_mac.py <Lun checkout> [<iPhone checkout>]

The Lun checkout (petterblaasmo/lun) has its dev build in build/Lun.app. It
runs hidden in a test world of its own, through that checkout's own
Tests/split_view.py, and syncs with the bench's `icloudpair`. The iPhone is
this checkout's Sync, or the other one's: PhonePeerTests, on the simulator.

An older checkout on either side shows how a device that hasn't been
updated gets on with one that has. Nothing can be right by itself there:
what is lost is listed, and the run fails only on what went wrong with
--both-new.
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

strict = "--both-new" in sys.argv
places = [a for a in sys.argv[1:] if not a.startswith("--")]
if not places: sys.exit(__doc__)
MAC = Path(places[0]).resolve()
PHONE = Path(places[1]).resolve() if len(places) > 1 else Path(__file__).resolve().parents[1]
sys.path.insert(0, str(MAC / "Tests"))
import split_view as sv  # noqa: E402

sv.use("phone-and-mac")


def site(name, url=None): return {"id": str(uuid.uuid4()).upper(), "title": name, "url": url or f"https://{name}.example/"}
def folder(name, kids): return {"id": str(uuid.uuid4()).upper(), "title": name, "children": kids}
def name(node): return node["url"].rstrip("/").split("/")[-1].replace(".example", "")
# By address: a page kept before its title has come is called by that.
def names(nodes): return sorted(n for node in nodes for n in (names(node["children"]) if "url" not in node else [name(node)]))
def but(nodes, title):
    return [{**n, "children": but(n["children"], title)} if "url" not in n else n for n in nodes if n["title"] != title]


SITES = [site(f"s{n}") for n in range(1, 20)] + [site("onmac", f"{sv.BASE}/onmac")]
# Twelve loose, five in one folder, three in another.
TREE = SITES[:12] + [folder("Reading", SITES[12:17]), folder("Old", SITES[17:])]
ALL = names(TREE)
# Past what one record holds together, and "Big" alone within it. Less than
# half are in "More": a list that has lost half is taken for a lost one.
BIG = folder("Big", [site(f"big{n}-" + "x" * 60) for n in range(3000)])
MORE = folder("More", [site(f"more{n}-" + "x" * 60) for n in range(2500)])


class Phone:
    def __init__(self):
        self.desk = tempfile.mkdtemp(prefix="lun-phone-peer-")
        self.n = 0
        self.log = open(f"{self.desk}/xcodebuild.log", "w")
        self.run = subprocess.Popen(["./test.sh", "PhonePeerTests"], cwd=PHONE, stdout=self.log, stderr=self.log,
                                    env={**os.environ, "TEST_RUNNER_LUN_PEER": self.desk})

    def tell(self, do, within=60, **more):
        n, self.n = self.n, self.n + 1
        aside = f"{self.desk}/order-{n}.writing"
        with open(aside, "w") as f: json.dump({"do": do, **more}, f)
        os.rename(aside, f"{self.desk}/order-{n}.json")
        answer, until = f"{self.desk}/answer-{n}.json", time.time() + within
        while not os.path.exists(answer):
            if self.run.poll() is not None or time.time() > until:
                sys.exit(f"the iPhone didn't answer '{do}': see {self.desk}/xcodebuild.log")
            time.sleep(0.02)
        self.last = json.load(open(answer))
        return self.last

    @property
    def marks(self): return self.last["marks"]

    def quit(self):
        with open(f"{self.desk}/order-{self.n}.json", "w") as f: json.dump({"do": "quit"}, f)
        try: self.run.wait(60)
        except subprocess.TimeoutExpired: self.run.terminate()
        self.log.close()
        if self.run.returncode == 0: shutil.rmtree(self.desk, ignore_errors=True)


def pair(action, **f): return sv.cmd({"do": "icloudpair", "action": action, **f})


def mac(want=None):
    """What the Mac has, from its own file, once that has been written."""
    until, have = time.time() + 5, None
    while time.time() < until:
        try: have = names(json.load(open(f"{sv.SUPPORT}/bookmarks.json")))
        except ValueError: pass
        if have == want: break
        time.sleep(0.2)
    return have


def cloud(path):
    """Every record in order, a folder in two of them one folder."""
    def together(nodes):
        out = []
        for node in nodes:
            same = next((o for o in out if "url" not in node and o["id"] == node["id"]), None)
            if same: same["children"] = together(same["children"] + node["children"])
            else: out.append(dict(node))
        return out
    parts = sorted((f[:-5] for f in os.listdir(path) if f.startswith("bookmarks")), key=lambda k: int((k.split(".") + ["1"])[1]))
    lists = [json.loads(base64.b64decode(json.load(open(f"{path}/{k}.json"))["data"])) for k in parts]
    return names(together([n for nodes in lists for n in nodes])), [len(nodes) and k or f"{k} (empty)" for k, nodes in zip(parts, lists)]


rows, folders, used, wrong = [], [], set(), 0


def agreed():
    """A Mac and an iPhone, joined, with the twenty on both."""
    if sv.pids(): pair("stop")
    sv.quit()
    sv.setup()
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump(TREE, open(f"{sv.SUPPORT}/bookmarks.json", "w"))
    sv.launch()
    used.update(sv.pids())
    path = tempfile.mkdtemp(prefix="lun-icloud-")
    folders.append(path)
    st = pair("start", folder=path)
    for _ in range(50):
        if st["joined"]: break
        time.sleep(0.1)
        st = pair("state")
    pair("sync")
    phone.tell("forget")
    phone.tell("launch", cloud=path)
    phone.tell("sync")
    pair("fetch"); pair("sync")
    if not mac(ALL) == names(phone.marks) == cloud(path)[0] == ALL: sys.exit(f"not agreed: {mac()}, {names(phone.marks)}")
    return path


def on_mac(name, keep=True):
    """A page bookmarked on the Mac, or let go, and offered."""
    sv.page(name)
    sv.cmd({"do": "keeppage", "keep": keep})
    time.sleep(2.5)


def settle(first="iPhone"):
    """What a few minutes of sync would do, each device in turn."""
    def of_phone(): phone.tell("fetch"); phone.tell("sync")
    def of_mac(): pair("fetch"); pair("sync")
    for turn in [of_phone, of_mac] * 3 if first == "iPhone" else [of_mac, of_phone] * 3: turn()


def case(name, path, want):
    global wrong
    want = sorted(want)
    there, parts = cloud(path)
    have = {"Mac": mac(want), "iPhone": names(phone.marks), "iCloud": there}
    def say(list_):
        lost, back = [n for n in want if n not in list_], [n for n in set(list_) if list_.count(n) > want.count(n)]
        few = lambda all_: ", ".join(n.split("-")[0] for n in all_[:3]) + (" …" if len(all_) > 3 else "")
        return "all" if list_ == want else f"{len(list_)}" + (f", lost {len(lost)} ({few(lost)})" if lost else "") + (f", not wanted {len(back)} ({few(back)})" if back else "")
    if any(list_ != want for list_ in have.values()): wrong += 1
    rows.append((name, len(want), *(say(list_) for list_ in have.values()), "+".join(parts)))
    print("  " + " | ".join(map(str, rows[-1])), flush=True)


phone = Phone()
try:
    phone.tell("state", within=900)

    path = agreed()
    phone.tell("end")
    phone.tell("launch", cloud=path, marks=[site("new")])
    settle()
    case("The iPhone lost its list and has one new", path, ALL + ["new"])

    path = agreed()
    phone.tell("end")
    phone.tell("launch", cloud=path, marks=TREE[:8])
    settle()
    case("The iPhone is back on an old list of eight", path, ALL)

    # Whose reaches iCloud first, and whose was added last (its stamp).
    for first, last in (("iPhone", "Mac"), ("Mac", "Mac"), ("Mac", "iPhone")):
        path = agreed()
        if last == "iPhone": on_mac("onmac2")
        phone.tell("bookmarks", marks=phone.marks + [site("onphone")])
        if last == "Mac": on_mac("onmac2")
        if first == "iPhone": phone.tell("sync"); pair("sync")
        else: pair("sync"); phone.tell("sync")
        settle(first)
        case(f"One added on each: the {first}'s sent first, the {last}'s newer", path, ALL + ["onmac2", "onphone"])

    path = agreed()
    phone.tell("bookmarks", marks=but(phone.marks, "s1"))
    settle()
    case("One deleted on the iPhone", path, [n for n in ALL if n != "s1"])

    path = agreed()
    on_mac("onmac", keep=False)
    settle("Mac")
    case("One deleted on the Mac", path, [n for n in ALL if n != "onmac"])

    path = agreed()
    phone.tell("bookmarks", marks=phone.marks + [BIG, MORE])
    settle()
    both = ALL + names([BIG, MORE])
    case("5,500 brought in on the iPhone: two records", path, both)
    on_mac("onmac2")
    settle("Mac")
    case("... then one added on the Mac", path, both + ["onmac2"])
    phone.tell("bookmarks", marks=but(phone.marks, "More"))
    settle()
    case("... then 2,500 deleted on the iPhone", path, ALL + names([BIG]) + ["onmac2"])
finally:
    if rows:
        head = ("case", "should be", "Mac", "iPhone", "iCloud", "records")
        print("\n| " + " | ".join(head) + " |\n|" + "---|" * len(head))
        for row in rows: print("| " + " | ".join(map(str, row)) + " |")
        print(f"\n{len(rows) - wrong} of {len(rows)} as they should be")
    phone.quit()
    try: pair("stop")
    except Exception as e: print("stop:", e)
    try: sv.finish()
    except Exception as e: print("finish:", e)
    subprocess.run(["defaults", "delete", sv.SUITE], capture_output=True)
    for pid in used: Path(sv.HOME, "Library/Preferences", f"com.lunbrowser.lun.icloudpair.{pid}.plist").unlink(missing_ok=True)
    for path in folders: shutil.rmtree(path, ignore_errors=True)
sys.exit(1 if strict and (wrong or not rows) else 0)
