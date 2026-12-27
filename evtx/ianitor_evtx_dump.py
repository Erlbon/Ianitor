"""ianitor_evtx_dump.py - the worker behind Ianitor's "Logs" window for Windows event logs (.evtx).

It reads an .evtx file WITHOUT the Windows Event Log API (wevtapi / Get-WinEvent), so it works on a PE whose event
log service is incomplete (LiberNT, 26 Dec 2026: Get-WinEvent -Path reads nothing there). It uses python-evtx
(engine/Evtx, Apache-2.0, unchanged upstream), which parses the binary EvtxChunk/BinXml format directly, and writes
the events the Logs window asks for as one JSON array on stdout.

Because python-evtx is Apache-2.0 (permissive, no copyleft), this file stays MIT like the rest of Ianitor. hexdump
(engine/hexdump.py, Public Domain) is a python-evtx import; it is not used on the read path.

Runs on the stick's embeddable Python 3.13 (PEroxide engine). Its python313._pth ignores PYTHONPATH and the script's
own folder, so the engine folder is put on sys.path below. Start it with -I.

Usage:
  ianitor_evtx_dump.py <file.evtx> [--levels 1,2,3] [--since <ISO-8601>] [--max N]

  --levels  keep only these Level values (1 Critical, 2 Error, 3 Warning, 4/0 Information, 5 Verbose); all if omitted
  --since   keep only events at or after this time (both sides compared in UTC); all ages if omitted
  --max     keep at most the newest N kept events (default 3000)

Output: a JSON array, OLDEST first, of objects
  {"t": ISO-8601 UTC time or "", "l": Level int (-1 if none), "p": provider name, "i": event id int (-1 if none),
   "d": [event-data strings, "Name=value" when the field is named]}.
A record python-evtx cannot parse is skipped and counted, so a damaged log still yields its good events; the counts
go to stderr as "evtx-dump: <read> read, <kept> kept, <unreadable> unreadable".
"""
import sys
import os
import json
import argparse
import collections
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "engine"))
from Evtx.Evtx import Evtx

NS = "{http://schemas.microsoft.com/win/2004/08/events/event}"


def _parse_time(s):
    if not s:
        return None
    try:
        t = datetime.fromisoformat(s)
    except ValueError:
        return None
    if t.tzinfo is None:
        t = t.replace(tzinfo=timezone.utc)
    return t


def _record(xml):
    root = ET.fromstring(xml)
    sysn = root.find(NS + "System")
    if sysn is None:
        return None
    prov = sysn.find(NS + "Provider")
    tc = sysn.find(NS + "TimeCreated")
    lvl_el = sysn.find(NS + "Level")
    lvl = ((lvl_el.text or "") if lvl_el is not None else "").strip()
    eid_el = sysn.find(NS + "EventID")
    eid = ((eid_el.text or "") if eid_el is not None else "").strip()
    data = []
    ed = root.find(NS + "EventData")
    if ed is not None:
        for d in ed.findall(NS + "Data"):
            v = (d.text or "").strip()
            if not v:
                continue
            name = d.get("Name")
            data.append((name + "=" + v) if name else v)
    return {
        "t": tc.get("SystemTime", "") if tc is not None else "",
        "l": int(lvl) if lvl.lstrip("-").isdigit() else -1,
        "p": prov.get("Name", "") if prov is not None else "",
        "i": int(eid) if eid.lstrip("-").isdigit() else -1,
        "d": data,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("path")
    ap.add_argument("--levels", default="")
    ap.add_argument("--since", default="")
    ap.add_argument("--max", type=int, default=3000)
    a = ap.parse_args()

    levels = None
    if a.levels.strip():
        levels = set(int(x) for x in a.levels.split(",") if x.strip().lstrip("-").isdigit())
    since = _parse_time(a.since.strip())
    kept = collections.deque(maxlen=max(1, a.max))
    total = 0
    bad = 0

    with Evtx(a.path) as log:
        for rec in log.records():
            total += 1
            try:
                r = _record(rec.xml())
            except Exception:
                bad += 1
                continue
            if r is None:
                bad += 1
                continue
            if levels is not None and r["l"] not in levels:
                continue
            if since is not None and r["t"]:
                rt = _parse_time(r["t"])
                if rt is not None and rt < since:
                    continue
            kept.append(r)

    sys.stderr.write("evtx-dump: %d read, %d kept, %d unreadable\n" % (total, len(kept), bad))
    sys.stdout.write(json.dumps(list(kept)))


if __name__ == "__main__":
    main()
