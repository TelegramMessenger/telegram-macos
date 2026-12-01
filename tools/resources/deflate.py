#!/usr/bin/env python3
import gzip
import os
import sys

source, target = sys.argv[1], sys.argv[2]
with open(source, 'rb') as handle:
    data = handle.read()
packed = gzip.compress(data, compresslevel=9, mtime=0)
os.makedirs(os.path.dirname(target), exist_ok=True)
temporary = target + '.tmp'
with open(temporary, 'wb') as handle:
    handle.write(packed)
os.replace(temporary, target)
print('deflate: %s %d -> %d bytes' % (os.path.basename(source), len(data), len(packed)))
