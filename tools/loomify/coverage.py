import difflib
import json
import os
import sys


def norm(lines):
    return [l.strip() for l in lines if l.strip() and "TODOLOOM" not in l]


def main():
    root = sys.argv[2] if len(sys.argv) > 2 else os.getcwd()
    cache = os.path.join(os.environ.get("LOOMIFY_CACHE") or os.path.expanduser("~/Library/Caches/loomify"), sys.argv[1])
    meta = json.load(open(os.path.join(cache, "meta.json")))
    total_final = total_kept = 0
    for rel in meta["files"]:
        gen_path = os.path.join(cache, os.path.basename(rel) + ".generated")
        final_path = os.path.join(root, rel)
        gen = norm(open(gen_path).read().splitlines())
        final = norm(open(final_path).read().splitlines()) if os.path.exists(final_path) else []
        sm = difflib.SequenceMatcher(a=gen, b=final, autojunk=False)
        kept = sum(b.size for b in sm.get_matching_blocks())
        total_final += len(final)
        total_kept += kept
        share = 100 * kept / len(final) if final else 0
        print("%-70s final %4d lines, %4d from loomify (%3.0f%%)" % (rel, len(final), kept, share))
    print("total: %d of %d final lines came from loomify (%.0f%%)" % (total_kept, total_final, 100 * total_kept / max(1, total_final)))


if __name__ == "__main__":
    main()
