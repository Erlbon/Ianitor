"""List distinct UTF-16 strings in a dump that contain a word (default: Exception). Usage:
python -I find_strings.py <file.dmp> [word] [max]"""
import re
import sys

path = sys.argv[1]
word = sys.argv[2] if len(sys.argv) > 2 else 'Exception'
limit = int(sys.argv[3]) if len(sys.argv) > 3 else 80
b = open(path, 'rb').read()
pat = re.compile(rb'(?:[\x20-\x7e]\x00){6,400}')
seen = {}
for m in pat.finditer(b):
    s = m.group().decode('utf-16-le')
    if word.lower() in s.lower():
        seen[s] = seen.get(s, 0) + 1
for s, n in sorted(seen.items(), key=lambda kv: -kv[1])[:limit]:
    print('%4d  %s' % (n, s[:300]))
print('distinct:', len(seen))
