import re
import sys

KEY_ID = re.compile(r'L10nKeyId\("((?:[^"\\]|\\.)*)"\)')


def main(source_path, output_path):
    with open(source_path, encoding="utf-8") as f:
        source = f.read()

    ids = {}
    keys = []

    def assign(match):
        key = match.group(1)
        if key not in ids:
            ids[key] = len(keys)
            keys.append(key)
        return str(ids[key])

    source = KEY_ID.sub(assign, source)

    offsets = [0]
    for key in keys:
        offsets.append(offsets[-1] + len(key.encode("utf-8")))

    rows = []
    for i in range(0, len(offsets), 16):
        rows.append("    " + ", ".join(str(o) for o in offsets[i:i + 16]))
    offsets_literal = "\n" + ",\n".join(rows) + "\n  "

    blob_literal = "".join(keys).replace("\\", "\\\\").replace('"', '\\"')

    for marker, value in (("L10N_KEY_OFFSETS", offsets_literal), ('"L10N_KEY_BLOB"', '"' + blob_literal + '"')):
        if source.count(marker) != 1:
            sys.exit("expected exactly one " + marker)
        source = source.replace(marker, value)

    with open(output_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(source)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
