import os
import sys

SOURCE_SUFFIXES = (".loom", ".mock.json")


def screen_folders(app):
    for root, directories, _ in os.walk(app):
        directories.sort()
        if os.path.basename(root) != "Loom":
            continue
        parent = os.path.dirname(root)
        if os.path.basename(parent) == "Resources" and os.path.basename(os.path.dirname(parent)) == "Contents" and os.path.dirname(os.path.dirname(parent)).endswith(".bundle"):
            yield root


def strip(app, check):
    removed = []
    kept = 0
    for folder in screen_folders(app):
        for name in sorted(os.listdir(folder)):
            path = os.path.join(folder, name)
            if not os.path.isfile(path) or os.path.islink(path):
                continue
            if name.endswith(".loomb"):
                kept += 1
            elif name.endswith(SOURCE_SUFFIXES):
                removed.append((path, os.path.getsize(path)))
    if check:
        if removed:
            listed = ", ".join(os.path.relpath(path, app) for path, _ in removed[:5])
            raise SystemExit("error: %s still ships %d Loom source file(s): %s" % (app, len(removed), listed))
        print("loom-strip-sources: %s ships %d compiled screens and no Loom sources" % (app, kept))
        return
    if kept == 0:
        raise SystemExit("error: %s has no compiled Loom screens; refusing to strip its sources" % app)
    for path, _ in removed:
        os.remove(path)
    print("loom-strip-sources: removed %d Loom source file(s), %d KB, kept %d compiled screens in %s" % (len(removed), sum(size for _, size in removed) // 1024, kept, app))


def main(arguments):
    check = "--check" in arguments
    paths = [argument for argument in arguments if argument != "--check"]
    if len(paths) != 1 or not os.path.isdir(os.path.join(paths[0], "Contents")):
        raise SystemExit("usage: loom-strip-sources.py [--check] <Telegram.app>")
    strip(paths[0], check)


if __name__ == "__main__":
    main(sys.argv[1:])
