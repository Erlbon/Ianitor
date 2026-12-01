"""Print long UTF-16 runs (stack traces, messages) that contain a word, in file order, with their offset.
Usage: python -I find_trace.py <file.dmp> [word] [minlen]"""
import re
import sys

path = sys.argv[1]
word = sys.argv[2] if len(sys.argv) > 2 else '   at '
minlen = int(sys.argv[3]) if len(sys.argv) > 3 else 40
b = open(path, 'rb').read()
pat = re.compile(rb'(?:[\x09\x0a\x0d\x20-\x7e]\x00){%d,}' % minlen)
for m in pat.finditer(b):
    s = m.group().decode('utf-16-le')
    if word in s:
        print('@0x%X len %d' % (m.start(), len(s)))
        print(s[:6000])
        print('-' * 60)
