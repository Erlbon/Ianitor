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
The order is that of the record numbers, not of the file: a full log goes on at its start, over its oldest events.
A place that cannot be read (a record, or a whole 64 KB chunk) is skipped and counted, so a damaged log still yields its
good events; the counts go to stderr as "evtx-dump: <read> read, <kept> kept, <unreadable> unreadable".
"""
import sys
import os
import json
import time
import heapq
import signal
import _thread
import argparse
import threading
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "engine"))
from Evtx.Evtx import Evtx, Record

NS = "{http://schemas.microsoft.com/win/2004/08/events/event}"


CHUNK = 0x10000
FIRST = 0x200               # the first record of a chunk
RECORD = b"\x2a\x2a\x00\x00"
STUCK_AFTER = 15            # seconds for one record; a good one takes a few milliseconds
STUCK_MAX = 5               # then the log is given up, so a read always ends


class _Stuck(BaseException):
    """One record took too long: a damaged table in a chunk can send python-evtx round for ever."""


class _Watch(threading.Thread):
    """Raises _Stuck in the main thread when it works on one record for longer than STUCK_AFTER."""

    def __init__(self):
        super().__init__(daemon=True)
        self._lock = threading.Lock()
        self._since = None
        signal.signal(signal.SIGINT, self._stop)
        self.start()

    def _stop(self, *_):
        raise _Stuck()

    def mark(self, since):
        with self._lock:
            self._since = since

    def run(self):
        while True:
            time.sleep(0.5)
            with self._lock:
                if self._since is not None and time.monotonic() - self._since > STUCK_AFTER:
                    self._since = None
                    _thread.interrupt_main()


def _chunks(log):
    """The chunks with events, the newest first, and how many could not be read."""
    head = log.get_file_header()
    known = head.chunk_count() if head.check_magic() else 0
    used, later, bad, seen = [], [], 0, 0
    for chunk in head.chunks(include_inactive=True):
        if chunk.check_magic():
            (used if seen < known else later).append(chunk)
        elif seen < known:
            bad += 1
        seen += 1
    if head.check_magic():
        bad += max(0, known - seen)     # the file was cut off
        # after a power cut the header does not know the newest chunks yet. An older chunk there is a leftover
        newest = max((c.log_first_record_number() for c in used), default=0)
        later = [c for c in later if head.is_dirty() and c.log_first_record_number() > newest]
    else:
        bad += 1
    return sorted(used + later, key=lambda c: c.log_first_record_number(), reverse=True), bad


def _size(chunk, pos):
    """The size of the whole record at pos, 0 when there is none."""
    if pos + 28 > CHUNK or chunk.unpack_binary(pos, 4) != RECORD:
        return 0
    size = chunk.unpack_dword(pos + 4)
    if size < 28 or pos + size > CHUNK or chunk.unpack_dword(pos + size - 4) != size:
        return 0
    return size


def _records(chunk):
    """Every record of a chunk, and None for each place that is not one. python-evtx stops at the first such place."""
    end = chunk.next_record_offset()
    if not FIRST <= end <= CHUNK:
        yield None
        end = CHUNK
    data = chunk.unpack_binary(0, CHUNK)
    pos, last = FIRST, None
    while pos < CHUNK:
        size = _size(chunk, pos)
        num = chunk.unpack_qword(pos + 8) if size else None
        # past the end that the chunk knows: only what follows on, as after a power cut. The rest is a leftover
        if pos >= end and (last is None or num != last + 1):
            return
        if size:
            yield Record(chunk._buf, chunk.offset() + pos, chunk)
            last = num
            pos += size
            continue
        yield None
        pos = data.find(RECORD, pos + 1, end)
        while pos >= 0 and not _size(chunk, pos):
            pos = data.find(RECORD, pos + 1, end)
        if pos < 0:
            return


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
    kept = []               # a heap of (record number, order of reading, event): the oldest goes out first
    total = 0
    stuck = 0
    watch = _Watch()

    with Evtx(a.path) as log:
        chunks, bad = _chunks(log)
        for n, chunk in enumerate(chunks):
            if stuck >= STUCK_MAX:
                bad += len(chunks) - n
                break
            for rec in _records(chunk):
                if stuck >= STUCK_MAX:
                    break
                if rec is None:
                    bad += 1
                    continue
                total += 1
                r = None
                try:
                    watch.mark(time.monotonic())
                    r = _record(rec.xml())
                    watch.mark(None)
                except _Stuck:
                    stuck += 1
                except Exception:
                    watch.mark(None)
                if r is None:
                    bad += 1
                    continue
                if levels is not None and r["l"] not in levels:
                    continue
                if since is not None and r["t"]:
                    rt = _parse_time(r["t"])
                    if rt is not None and rt < since:
                        continue
                heapq.heappush(kept, (rec.record_num(), total, r))
                if len(kept) > max(1, a.max):
                    heapq.heappop(kept)

    sys.stderr.write("evtx-dump: %d read, %d kept, %d unreadable\n" % (total, len(kept), bad))
    sys.stdout.write(json.dumps([k[2] for k in sorted(kept)]))


if __name__ == "__main__":
    main()
