"""Ianitor upstream table: refresh and rebuild.

Usage (python -I update.py [--offline] [--manifest PATH]):
  reads   programs.json  (what we use, our patches, issues read: edited by hand)
          tools-manifest.json  (drift check: pinned versions must still match programs.json)
  asks    GitHub through `gh api` (read-only) for newest release, newest commit, ahead_by, our posted reports
  writes  out/data.json (new snapshot; the old one becomes out/data-prev.json), out/CHANGES.md, out/TABLE.md, out/index.html (out/ is not in git)
--offline: no gh calls, re-render from data.json.
"""
import html, json, os, re, shutil, subprocess, sys, datetime
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
MANIFEST = os.path.join(HERE, "..", "..", "tools-manifest.json")
OUT = os.path.join(HERE, "out")
os.makedirs(OUT, exist_ok=True)
if "--manifest" in sys.argv:
    MANIFEST = sys.argv[sys.argv.index("--manifest") + 1]
OFFLINE = "--offline" in sys.argv
TODAY = datetime.date.today().isoformat()


def gh(path):
    try:
        p = subprocess.run(["gh", "api", path], capture_output=True, text=True, encoding="utf-8", timeout=60)
    except subprocess.TimeoutExpired:
        return {"_err": "gh timed out after 60 s"}
    except OSError as e:
        return {"_err": "cannot run gh: %s" % e}
    if p.returncode:
        return {"_err": (p.stderr or p.stdout).strip()[:160]}
    try:
        return json.loads(p.stdout)
    except ValueError as e:
        return {"_err": str(e)}


def day(s):
    return s[:10] if s else None


def fetch(p):
    repo = p["repo"]
    d = {}
    info = gh("repos/" + repo)
    if "_err" in info:
        return {"err": info["_err"]}
    br = info["default_branch"]
    d["branch"] = br
    d["open"] = info["open_issues_count"]
    c = gh("repos/%s/commits/%s" % (repo, br))
    d["head"] = c.get("sha", "")[:7]
    d["head_date"] = day(c.get("commit", {}).get("committer", {}).get("date"))
    r = gh("repos/%s/releases/latest" % repo)
    d["rel"] = None if "_err" in r else {"tag": r["tag_name"], "date": day(r["published_at"])}
    if d["rel"] is None:
        t = gh("repos/%s/tags?per_page=1" % repo)
        d["newest_tag"] = t[0]["name"] if isinstance(t, list) and t else None
    ref = p.get("ours_ref")
    if ref:
        oc = gh("repos/%s/commits/%s" % (repo, ref))
        d["ours_sha"] = oc.get("sha", "")[:7]
        d["ours_date"] = day(oc.get("commit", {}).get("committer", {}).get("date"))
        if p.get("compare_ref") != "skip":
            target = p.get("compare_ref") or br
            cmp_ = gh("repos/%s/compare/%s...%s" % (repo, ref, target))
            if "_err" in cmp_:
                d["cmp_err"] = cmp_["_err"]
            else:
                d["ahead"] = cmp_["ahead_by"]
                d["behind"] = cmp_["behind_by"]
    pt = p.get("ported")
    if pt:
        # ported code: our state = the newest commit of that file on the day of the port; then count later changes
        first = gh("repos/%s/commits?path=%s&until=%sT23:59:59Z&per_page=1" % (repo, pt["path"], pt["date"]))
        if isinstance(first, list) and first:
            d["ours_sha"] = first[0]["sha"][:7]
            d["ours_date"] = day(first[0]["commit"]["committer"]["date"])
        later = gh("repos/%s/commits?path=%s&since=%sT23:59:59Z&per_page=100" % (repo, pt["path"], pt["date"]))
        if isinstance(later, list):
            d["file_changes"] = len(later)
    return d


def fetch_reports(reports):
    out = {}
    for rp in reports:
        repo, n = rp.split("#")
        i = gh("repos/%s/issues/%s" % (repo, n))
        if "_err" in i:
            out[rp] = {"err": i["_err"]}
            continue
        out[rp] = {"state": i["state"], "comments": i["comments"], "updated": day(i["updated_at"]), "title": i["title"][:90]}
    return out


def fetch_lists(repos):
    out = {}
    for repo in repos:
        l = gh("repos/%s/issues?state=open&sort=created&direction=desc&per_page=15" % repo)
        if isinstance(l, list):
            out[repo] = [{"n": x["number"], "title": x["title"][:90], "pr": "pull_request" in x, "date": day(x["created_at"])} for x in l]
    return out


def read_drift_sources(prog):
    """Returns (text, ids, known, what). 'manifest' mode (Ianitor): tools-manifest.json. 'csproj' mode (Roda): every
    .csproj and .props file under the repo root, packages found vs. packages_known."""
    mode = prog.get("drift", {}).get("mode", "manifest")
    if mode == "csproj":
        root = os.path.abspath(os.path.join(HERE, "..", ".."))
        text = ""
        for dp, dn, fn in os.walk(root):
            dn[:] = [x for x in dn if x not in (".git", "bin", "obj", "out", "node_modules")]
            for f in fn:
                if f.endswith(".csproj") or f.endswith(".props"):
                    text += open(os.path.join(dp, f), encoding="utf-8", errors="replace").read()
        ids = sorted(set(re.findall(r'PackageReference Include="([^"]+)"', text)))
        return text, ids, prog.get("packages_known", []), "project files"
    if not os.path.exists(MANIFEST):
        return None, [], [], "manifest"
    text = open(MANIFEST, encoding="utf-8").read()
    try:
        ids = [t["id"] for t in json.loads(text)["tools"]]
    except Exception:
        return None, [], [], "manifest"
    return text, ids, prog.get("manifest_known", []), "manifest"


def manifest_check(prog):
    text, ids, known, what = read_drift_sources(prog)
    if text is None:
        return ["%s not found or unreadable" % what]
    warn = []
    for i in ids:
        if i not in known:
            warn.append("the %s has a new entry '%s': add or map a row in programs.json (and add it to the known list)" % (what, i))
    for p in prog["programs"]:
        tok = p.get("manifest_token")
        if tok and tok not in text:
            warn.append("%s: the %s no longer mention '%s': the pinned version probably changed; update ours_ref and ours_label in programs.json" % (p["repo"], what, tok))
    return warn


def diff(old, new, prog):
    ch = []
    for p in prog["programs"]:
        k = p["repo"] + "|" + p["id"]
        o, n = old.get("repos", {}).get(k), new["repos"].get(k)
        if not o or not n or "err" in n or "err" in o:
            continue
        name = p["program"]
        if (o.get("rel") or {}).get("tag") != (n.get("rel") or {}).get("tag") and n.get("rel"):
            ch.append("NEW RELEASE  %s: %s -> %s (%s)" % (name, (o.get("rel") or {}).get("tag", "none"), n["rel"]["tag"], n["rel"]["date"]))
        if o.get("head") != n.get("head"):
            a = ""
            if "ahead" in n and "ahead" in o:
                a = " (commits since ours: %s -> %s)" % (o["ahead"], n["ahead"])
            ch.append("new commits   %s: head %s -> %s, %s%s" % (name, o.get("head"), n.get("head"), n.get("head_date"), a))
        if n.get("file_changes") and n.get("file_changes") != o.get("file_changes"):
            ch.append("ported file changed upstream  %s: %s change(s) since the port" % (name, n["file_changes"]))
        if o.get("ahead") == 0 and n.get("ahead", 0) > 0:
            ch.append("NOW BEHIND    %s: current before, %s commits ahead now" % (name, n["ahead"]))
    for rp, n in new["reports"].items():
        o = old.get("reports", {}).get(rp)
        if o and "err" not in n and "err" not in o:
            if n["comments"] != o["comments"]:
                ch.append("REPLY on our report %s: comments %s -> %s (%s)" % (rp, o["comments"], n["comments"], n["updated"]))
            if n["state"] != o["state"]:
                ch.append("our report %s is now %s" % (rp, n["state"]))
    for repo, items in new["lists"].items():
        prev = max([x["n"] for x in old.get("lists", {}).get(repo, [])] or [0])
        if prev:
            for x in items:
                if x["n"] > prev:
                    ch.append("new %s on %s: #%s %s (%s)" % ("PR" if x["pr"] else "issue", repo, x["n"], x["title"], x["date"]))
    return ch


def behind_n(d):
    return d.get("ahead", d.get("file_changes", 0)) or 0


def status(p, d):
    if not d or "err" in d:
        return ("unknown", "gh error")
    if p.get("ported"):
        n = d.get("file_changes")
        if n is None:
            return ("na", "not found")
        return ("ok", "file unchanged") if n == 0 else ("behind", "%s changes" % n)
    if not p.get("ours_ref"):
        return ("na", "release only")
    if p.get("compare_ref") == "skip":
        return ("na", "not comparable")
    a = d.get("ahead")
    if a is None:
        return ("na", "not found")
    if a == 0:
        return ("ok", "current")
    return ("behind", "%s commits" % a)


def rel_text(p, d):
    if p.get("rel_override"):
        return p["rel_override"]
    if d.get("rel"):
        return "%s, %s" % (d["rel"]["tag"], d["rel"]["date"])
    if d.get("newest_tag"):
        return "none (newest tag %s)" % d["newest_tag"]
    return "none on GitHub"


def short_rel(p, d):
    if "err" in d:
        return "gh error"
    s = rel_text(p, d)
    if s.startswith("none (newest tag "):
        return "tag " + s[len("none (newest tag "):].rstrip(")")
    return s


def ours_text(p, d):
    s = p["ours_label"]
    if d.get("ours_date"):
        s += ", " + d["ours_date"]
    if d.get("ours_sha") and d["ours_sha"] not in s:
        s += " (commit %s)" % d["ours_sha"]
    return s


def head_text(p, d):
    return "%s, %s (%s)" % (d.get("head"), d.get("head_date"), d.get("branch"))


def ahead_text(p, d):
    if "err" in d:
        return "gh error: " + d["err"]
    base = ""
    if p.get("ported"):
        n = d.get("file_changes")
        base = "not found" if n is None else ("none" if n == 0 else "%s%s change%s to the ported file since the port (%s)" % (n, "+" if n >= 100 else "", "" if n == 1 else "s", p["ported"]["date"]))
    elif p.get("ours_ref") and p.get("compare_ref") != "skip":
        base = str(d["ahead"]) if "ahead" in d else "not found (%s)" % d.get("cmp_err", "")
    note = p.get("ahead_note", "")
    if base and note:
        return "%s (%s)" % (base, note)
    return base or note or "not found"


LINK = re.compile(r"\[([^\]]+)\]\((https?://[^)]+)\)")


def h(s):
    return LINK.sub(lambda m: '<a href="%s">%s</a>' % (m.group(2), m.group(1)), html.escape(s))


def read_state(s):
    t = s.lower()
    return "yes" if t.startswith("yes") else "partly" if t.startswith("partly") else "no" if t.startswith("no") else "na"


CSS = """
:root{--bg:#fafaf7;--fg:#1d2330;--mut:#5d6677;--line:#d9dbe0;--card:#fff;--acc:#a85f00;--head:#eef0f4;--ok:#1d6b3a;--bad:#a8321f;--warn:#8a6100}
@media (prefers-color-scheme:dark){:root:not([data-theme=light]){--bg:#171c27;--fg:#e6e9ef;--mut:#8a93a3;--line:#313b4f;--card:#1e2535;--acc:#e8a33d;--head:#121722;--ok:#7fb98a;--bad:#e08a7c;--warn:#e8c06a}}
:root[data-theme=dark]{--bg:#171c27;--fg:#e6e9ef;--mut:#8a93a3;--line:#313b4f;--card:#1e2535;--acc:#e8a33d;--head:#121722;--ok:#7fb98a;--bad:#e08a7c;--warn:#e8c06a}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 Calibri,Segoe UI,system-ui,sans-serif}
main{padding:16px;max-width:1100px;margin:0 auto}h1{font-size:1.35rem;margin:0 0 4px}h2{font-size:1.1rem;margin:26px 0 8px;color:var(--acc)}
p,.sub{color:var(--mut);margin:4px 0 10px}code{font-size:.9em}
.box{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:10px 14px;margin:10px 0}
.box.warn{border-color:var(--warn)}.box ul{margin:4px 0;padding-left:20px}
table.ov{border-collapse:collapse;width:100%;font-size:.92rem}table.ov th,table.ov td{padding:5px 8px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}
table.ov th{background:var(--head)}.tag{display:inline-block;padding:0 7px;border-radius:9px;border:1px solid var(--line);font-size:.8rem;white-space:nowrap}
.ok{color:var(--ok);border-color:var(--ok)}.behind{color:var(--bad);border-color:var(--bad)}.na,.unknown{color:var(--mut)}.partly{color:var(--warn);border-color:var(--warn)}.yes{color:var(--ok);border-color:var(--ok)}.no{color:var(--bad);border-color:var(--bad)}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:12px 14px;margin:10px 0}
.card h3{margin:0 0 2px;font-size:1.02rem}.card .repo{color:var(--mut);font-size:.88rem;word-break:break-all}
.card dl{margin:8px 0 0;display:grid;grid-template-columns:minmax(120px,170px) 1fr;gap:4px 12px}.card dt{color:var(--mut);font-size:.88rem}.card dd{margin:0;min-width:0;overflow-wrap:anywhere}
@media (max-width:640px){table.ov th:nth-child(5),table.ov td:nth-child(5){display:none}table.ov{font-size:.85rem}.card dl{grid-template-columns:1fr}.card dt{margin-top:6px}}
details summary{cursor:pointer;color:var(--acc)}details ul{margin:4px 0;padding-left:18px}a{color:var(--acc)}
"""


def build(prog, data, changes, warns, prev_date):
    R = data["repos"]
    rows = []
    for p in prog["programs"]:
        d = R.get(p["repo"] + "|" + p["id"], {"err": "no data"})
        rows.append((p, d, status(p, d)))
    summary_behind = sorted([r for r in rows if r[2][0] == "behind"], key=lambda r: -behind_n(r[1]))
    never = [r[0]["program"] for r in rows if read_state(r[0]["issues_read"]) == "no"]
    # ---- markdown
    TITLE = prog.get("title", "Ianitor")
    L = ["# %s: every GitHub program, our version against upstream" % TITLE, "",
         "Refreshed %s by `update.py` (gh calls, read-only). 'Commits since ours' = gh compare ahead_by. Edit `programs.json`, then run `python -I update.py`." % data["date"], ""]
    if warns:
        L += ["## Warnings (drift)", ""] + ["- " + w for w in warns] + [""]
    L += ["## Changes since the last run (%s)" % (prev_date or "first run"), ""] + (["- " + c for c in changes] or ["- none"]) + [""]
    for sa in prog.get("see_also", []):
        L += ["See also: " + sa, ""]
    L += ["## Our posted reports", ""] if data["reports"] else []
    for rp, n in data["reports"].items():
        L.append("- %s: %s" % (rp, ("%s, %s comments, updated %s: %s" % (n["state"], n["comments"], n["updated"], n["title"])) if "err" not in n else n["err"]))
    L += ["", "## Overview", "", "| Program | Ours | Newest release | Behind | Issues read |", "|---|---|---|---|---|"]
    for p, d, st in rows:
        L.append("| %s | %s | %s | %s | %s |" % (p["program"], p["ours_label"], rel_text(p, d) if "err" not in d else "gh error", st[1], read_state(p["issues_read"])))
    L += ["", "## Details", ""]
    grp = None
    for p, d, st in rows:
        if p["group"] != grp:
            grp = p["group"]
            L += ["### " + grp, ""]
        L += ["**%s** (%s%s)" % (p["program"], p["repo"], (" " + p["repo_note"]) if p["repo_note"] else ""), "",
              "- Ours: %s" % ours_text(p, d),
              "- Upstream release: %s" % (rel_text(p, d) if "err" not in d else "gh error"),
              "- Upstream newest commit: %s" % (head_text(p, d) if "err" not in d else "gh error"),
              "- Commits since ours: %s" % ahead_text(p, d),
              "- Our patches: " + ("; ".join(p["patches"]) or "none"),
              "- Went upstream: " + ("; ".join(p["sent"]) or "nothing"),
              "- Issues read: %s" % p["issues_read"], ""]
    L += ["## Not on GitHub", "", "| Program | Where it lives | Notes |", "|---|---|---|"]
    for n in prog["non_github"]:
        L.append("| %s | %s | %s |" % (n["program"], n["where"], n["notes"]))
    L.append("")
    open(os.path.join(OUT, "TABLE.md"), "w", encoding="utf-8", newline="\n").write("\n".join(L))
    # ---- html
    P = ['<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
         '<title>%s upstream table</title><style>%s</style></head><body><main>' % (html.escape(TITLE), CSS),
         "<h1>%s: our programs against upstream</h1>" % html.escape(TITLE),
         '<div class="sub">Refreshed %s. Numbers from gh (read-only); "behind" = commits upstream since our version. Rerun: <code>python -I update.py</code></div>' % h(data["date"])]
    if warns:
        P.append('<div class="box warn"><b>Drift</b><ul>%s</ul></div>' % "".join("<li>%s</li>" % h(w) for w in warns))
    P.append('<div class="box"><b>Changes since the last run (%s)</b><ul>%s</ul></div>' % (h(prev_date or "first run"), "".join("<li>%s</li>" % h(c) for c in changes) or "<li>none</li>"))
    P.append('<div class="box"><b>Most behind:</b> %s<br><b>Issues never read:</b> %s</div>' % (
        h(", ".join("%s (%s)" % (r[0]["program"].split(" (")[0], behind_n(r[1])) for r in summary_behind[:8])), h(", ".join(x.split(" (")[0] for x in never))))
    for sa in prog.get("see_also", []):
        P.append('<div class="box"><b>See also:</b> %s</div>' % h(sa))
    if data["reports"]:
        P.append('<div class="box"><b>Our posted reports</b><ul>%s</ul></div>' % "".join(
            "<li>%s: %s</li>" % (h(rp), h(("%s, %s comments, updated %s" % (n["state"], n["comments"], n["updated"])) if "err" not in n else n["err"])) for rp, n in data["reports"].items()))
    P.append('<h2>Overview</h2><table class="ov"><thead><tr><th>Program</th><th>Ours</th><th>Newest release</th><th>Behind</th><th>Issues read</th></tr></thead><tbody>')
    for p, d, st in rows:
        P.append('<tr><td>%s</td><td>%s</td><td>%s</td><td><span class="tag %s">%s</span></td><td><span class="tag %s">%s</span></td></tr>' % (
            h(p["program"].split(" (")[0]), h(p["ours_label"].split(" (")[0].split(", patched")[0].replace("git ", "")), h(short_rel(p, d)), st[0], h(st[1]), read_state(p["issues_read"]), read_state(p["issues_read"])))
    P.append("</tbody></table><h2>Details</h2>")
    for p, d, st in rows:
        P.append('<div class="card"><h3>%s <span class="tag %s">%s</span></h3><div class="repo">%s %s</div><dl>' % (h(p["program"]), st[0], h(st[1]), h(p["repo"]), h(p["repo_note"])))
        P.append("<dt>Ours</dt><dd>%s</dd>" % h(ours_text(p, d)))
        P.append("<dt>Upstream release</dt><dd>%s</dd>" % h(rel_text(p, d) if "err" not in d else "gh error"))
        P.append("<dt>Upstream newest commit</dt><dd>%s</dd>" % h(head_text(p, d) if "err" not in d else "gh error"))
        P.append("<dt>Commits since ours</dt><dd>%s</dd>" % h(ahead_text(p, d)))
        pat = "".join("<li>%s</li>" % h(x) for x in p["patches"])
        snt = "".join("<li>%s</li>" % h(x) for x in p["sent"])
        P.append("<dt>Our patches</dt><dd>%s</dd>" % ("<details><summary>%d item%s</summary><ul>%s</ul></details>" % (len(p["patches"]), "" if len(p["patches"]) == 1 else "s", pat) if len(p["patches"]) > 2 or p["patches"] and len(p["patches"][0]) > 120 else "<ul>%s</ul>" % pat))
        P.append("<dt>Went upstream</dt><dd>%s</dd>" % (("<ul>%s</ul>" % snt) if snt else "nothing"))
        P.append('<dt>Issues read</dt><dd><span class="tag %s">%s</span> %s</dd></dl></div>' % (read_state(p["issues_read"]), read_state(p["issues_read"]), h(p["issues_read"])))
    P.append("<h2>Not on GitHub</h2>")
    for n in prog["non_github"]:
        P.append('<div class="card"><h3>%s</h3><div class="repo">%s</div><div>%s</div></div>' % (h(n["program"]), h(n["where"]), h(n["notes"])))
    P.append("</main></body></html>")
    open(os.path.join(OUT, "index.html"), "w", encoding="utf-8", newline="\n").write("".join(P))
    return summary_behind, never


def keep_last_good(old, new):
    """A failed lookup (an 'err' row, or a list that was not fetched) keeps the last good row of the old snapshot, marked
    'stale' with the new error, so one offline or rate-limited run does not hide the next real change."""
    for section in ("repos", "reports"):
        for k, row in list(new.get(section, {}).items()):
            prev = old.get(section, {}).get(k)
            if "err" in row and prev and "err" not in prev:
                kept = dict(prev)
                kept["stale"] = row["err"]
                new[section][k] = kept
    for repo, items in old.get("lists", {}).items():
        if repo not in new.get("lists", {}):
            new.setdefault("lists", {})[repo] = items
    return new


def main():
    prog = json.load(open(os.path.join(HERE, "programs.json"), encoding="utf-8"))
    warns = manifest_check(prog)
    dpath = os.path.join(OUT, "data.json")
    old = json.load(open(dpath, encoding="utf-8")) if os.path.exists(dpath) else {}
    if "repos" not in old:
        old = {}
    if OFFLINE:
        if not old:
            sys.exit("--offline needs an earlier run: %s is missing or has no data. Run once without --offline." % dpath)
        new = old
        changes, prev_date = new.get("changes", []), new.get("prev_date")
    else:
        with ThreadPoolExecutor(6) as ex:
            res = list(ex.map(fetch, prog["programs"]))
        new = {"date": TODAY, "repos": {p["repo"] + "|" + p["id"]: r for p, r in zip(prog["programs"], res)},
               "reports": fetch_reports(prog["our_reports"]), "lists": fetch_lists(prog["watch_issue_lists"])}
        keep_last_good(old, new)
        prev_date = old.get("date")
        changes = diff(old, new, prog) if old else []
        new["changes"], new["prev_date"] = changes, prev_date
        if old:
            shutil.copyfile(dpath, os.path.join(OUT, "data-prev.json"))
        json.dump(new, open(dpath, "w", encoding="utf-8"), indent=1)
    behind, never = build(prog, new, changes, warns, prev_date)
    open(os.path.join(OUT, "CHANGES.md"), "w", encoding="utf-8", newline="\n").write(
        "# Changes since %s (run of %s)\n\n%s\n" % (prev_date or "first run", new["date"], "\n".join("- " + c for c in changes) or "- none"))
    print("rows:", len(prog["programs"]), "| errors:", sum(1 for r in new["repos"].values() if "err" in r),
          "| kept from the last good run:", sum(1 for r in new["repos"].values() if "stale" in r))
    for w in warns:
        print("WARNING:", w)
    for c in changes:
        print(c)
    print("most behind:", ", ".join("%s %s" % (r[0]["repo"], behind_n(r[1])) for r in behind[:6]))


main()
