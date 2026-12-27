import struct
import subprocess
import sys
from statistics import median


def large(count, packed):
    data = bytearray(b"%PDF-1.7\n")
    offsets = [0]

    def obj(body):
        offsets.append(len(data))
        data.extend(b"%d 0 obj\n" % (len(offsets)-1) + body + b"\nendobj\n")

    obj(b"<</Type/Catalog/Pages 2 0 R>>")
    first = 4 if packed else 3
    kids = b" ".join(b"%d 0 R" % i for i in range(first, first + count))
    obj(b"<</Type/Pages/MediaBox[0 0 612 792]/Rotate 90/Resources<</ProcSet[/PDF/Text]>>/Count %d/Kids[" % count
        + kids + b"]>>")
    page = b"<</Type/Page/Parent 2 0 R/Contents 1 0 R/UserUnit 1.25>>\n"
    if packed:
        head = b"".join(b"%d %d " % (i + first, i * len(page)) for i in range(count))
        contents = head + page * count
        obj(b"<</Type/ObjStm/N %d/First %d/Length %d>>\nstream\n" % (count, len(head), len(contents))
            + contents + b"\nendstream")
        start = len(data)
        rows = b"".join(struct.pack(">BII", 1, x, 0) for x in offsets[1:])
        rows += b"".join(struct.pack(">BII", 2, 3, i) for i in range(count))
        data.extend(b"%d 0 obj\n<</Type/XRef/Root 1 0 R/Size %d/Index[1 %d]/W[1 4 4]/Length %d>>\nstream\n"
                    % (4 + count, 5 + count, 3 + count, len(rows)) + rows + b"\nendstream\nendobj\n")
    else:
        for _ in range(count):
            obj(page)
        start = len(data)
        data.extend(b"xref\n0 %d\n0000000000 65535 f \n" % len(offsets))
        data.extend(b"".join(b"%010d 00000 n \n" % i for i in offsets[1:]))
        data.extend(b"trailer\n<</Size %d/Root 1 0 R>>\n" % len(offsets))
    return data + b"startxref\n%d\n%%%%EOF\n" % start


def measure(work, programs):
    time = ["/usr/bin/time", "-f", "%M"] if sys.platform == "linux" else []
    for count in (2000, 20000, 60000):
        for packed in (False, True):
            path = work / "large.pdf"
            path.write_bytes(large(count, packed))
            results = {prog: [] for prog in programs}
            budgets = set()
            for _ in range(9):
                for prog, samples in results.items():
                    run = subprocess.run(time + [prog, path], check=True, capture_output=True, text=True)
                    pages, left, ns = map(int, run.stdout.split())
                    if pages != count:
                        raise ValueError(f"Expected {count} pages, got {pages}")
                    budgets.add(left)
                    samples.append((ns / 1e6, int(run.stderr) / 1024 if time else None))
            if len(budgets) != 1:
                raise ValueError(f"Different work left: {budgets}")
            for prog, samples in results.items():
                elapsed, rss = zip(*samples)
                memory = f"{median(rss):.3f} MiB" if time else ""
                print(count, "packed" if packed else "classic", prog.name, f"{median(elapsed):.3f} ms", memory, flush=True)
