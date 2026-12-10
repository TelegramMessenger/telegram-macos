#!/usr/bin/env python3
import argparse
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from lint_deps import Graph, SHARED_COMPONENTS, category, xcode_product_links


def package_kind(graph, package):
    base = category(graph, package)
    if package.dir_name in SHARED_COMPONENTS:
        return "shared"
    return base


def build_fanout(root):
    graph = Graph(root)
    packages = {
        name: pkg
        for name, pkg in graph.packages.items()
        if pkg.rel.startswith("packages/")
    }

    non_test_targets = {}
    for pkg in packages.values():
        for tname, target in pkg.targets.items():
            if target.is_test or target.kind in ("plugin", "binary", "system", "macro"):
                continue
            non_test_targets[tname] = target

    target_deps = {tname: set() for tname in non_test_targets}
    for tname, target in non_test_targets.items():
        for dep in target.dependencies:
            for mod in dep.modules:
                if mod in non_test_targets and mod != tname:
                    target_deps[tname].add(mod)

    reverse_target_deps = {tname: set() for tname in non_test_targets}
    for src, dsts in target_deps.items():
        for dst in dsts:
            reverse_target_deps[dst].add(src)

    product_to_targets = {}
    for pkg in packages.values():
        for pname, tlist in pkg.products.items():
            product_to_targets[pname] = [t for t in tlist if t in non_test_targets]
        for tname in pkg.targets:
            if tname in non_test_targets:
                product_to_targets.setdefault(tname, [tname])

    app_links = xcode_product_links(root).get("Telegram", [])
    app_direct_targets = set()
    for prod in app_links:
        app_direct_targets.update(product_to_targets.get(prod, ()))

    app_target_closure = set()
    stack = list(app_direct_targets)
    while stack:
        cur = stack.pop()
        if cur in app_target_closure:
            continue
        app_target_closure.add(cur)
        for nxt in target_deps.get(cur, ()):
            if nxt not in app_target_closure:
                stack.append(nxt)

    target_swift_counts = {}
    for tname, target in non_test_targets.items():
        total = 0
        if target.directory and os.path.isdir(target.directory):
            for dirpath, dirnames, filenames in os.walk(target.directory):
                dirnames[:] = [d for d in dirnames if not d.startswith(".") and d != ".build"]
                for fn in filenames:
                    if fn.endswith(".swift"):
                        total += 1
        target_swift_counts[tname] = total

    def target_reach(seed_targets):
        visited = set()
        queue = []
        for s in seed_targets:
            for nxt in reverse_target_deps.get(s, ()):
                if nxt not in visited:
                    queue.append(nxt)
        while queue:
            cur = queue.pop()
            if cur in visited:
                continue
            visited.add(cur)
            for nxt in reverse_target_deps.get(cur, ()):
                if nxt not in visited:
                    queue.append(nxt)
        visited -= set(seed_targets)
        return visited

    results = {}
    for name, pkg in packages.items():
        own_targets = [
            tname for tname in pkg.targets
            if tname in non_test_targets
        ]
        affected_targets = target_reach(own_targets)
        direct_target_set = set()
        for tname in own_targets:
            direct_target_set.update(reverse_target_deps.get(tname, ()))
        direct_target_set -= set(own_targets)

        direct_pkgs = sorted({non_test_targets[t].package.dir_name for t in direct_target_set} - {name})
        trans_pkgs = sorted({non_test_targets[t].package.dir_name for t in affected_targets} - {name})
        in_app = 1 if any(t in app_target_closure for t in own_targets) else 0
        own_dep_pkgs = {
            non_test_targets[d].package.dir_name
            for t in own_targets
            for d in target_deps.get(t, ())
        } - {name}
        trans_swift_files = sum(
            target_swift_counts[t]
            for t in affected_targets
            if non_test_targets[t].package.dir_name != name
        )

        results[name] = {
            "package": name,
            "kind": package_kind(graph, pkg),
            "fanout": len(trans_pkgs) + in_app,
            "trans_pkgs": len(trans_pkgs),
            "direct_pkgs": len(direct_pkgs),
            "app": in_app,
            "deps": len(own_dep_pkgs),
            "trans_swift_files": trans_swift_files,
            "direct_dependents": direct_pkgs,
            "trans_dependents": trans_pkgs,
            "targets": sorted(own_targets),
        }
    return results


def format_table(rows):
    lines = [
        "| Package | Kind | Fan-out | Trans pkgs | Direct pkgs | App | Trans Swift files |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for r in rows:
        lines.append(
            f"| `{r['package']}` | {r['kind']} | {r['fanout']} | {r['trans_pkgs']} | {r['direct_pkgs']} | {r['app']} | {r['trans_swift_files']} |"
        )
    return "\n".join(lines)


def format_diff(before, after):
    changed = []
    all_names = sorted(set(before) | set(after))
    for name in all_names:
        b = before.get(name)
        a = after.get(name)
        bf = b["fanout"] if b else 0
        af = a["fanout"] if a else 0
        bt = b["trans_pkgs"] if b else 0
        at = a["trans_pkgs"] if a else 0
        bd = b["direct_pkgs"] if b else 0
        ad = a["direct_pkgs"] if a else 0
        if (bf, bt, bd) != (af, at, ad):
            kind = a["kind"] if a else b["kind"]
            changed.append((af - bf, -bf, name, kind, bf, af, bt, at, bd, ad))
    changed.sort()
    lines = [
        "| Package | Kind | Fan-out before | Fan-out after | Delta | Direct pkgs |",
        "|---|---|---:|---:|---:|---|",
    ]
    for delta, _, name, kind, bf, af, bt, at, bd, ad in changed:
        sign = f"{delta:+d}"
        lines.append(f"| `{name}` | {kind} | {bf} | {af} | {sign} | {bd} -> {ad} |")
    return "\n".join(lines)


def main(argv):
    parser = argparse.ArgumentParser(prog="package-fanout.py")
    parser.add_argument("packages", nargs="*")
    parser.add_argument("--root", default=os.getcwd())
    parser.add_argument("--top", type=int, default=20)
    parser.add_argument(
        "--kind",
        choices=("feature", "screen", "all", "non-hub"),
        default="feature",
    )
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--diff")
    args = parser.parse_args(argv)

    data = build_fanout(args.root)
    target_to_pkg = {}
    for pname, info in data.items():
        for t in info["targets"]:
            target_to_pkg[t] = pname

    if args.diff:
        with open(args.diff, encoding="utf-8") as fh:
            before = json.load(fh)
        print(format_diff(before, data))
        return 0

    if args.json:
        print(json.dumps(data, indent=2, sort_keys=True))
        return 0

    if args.packages:
        for name in args.packages:
            pkg_name = name if name in data else target_to_pkg.get(name)
            info = data.get(pkg_name) if pkg_name else None
            if info is None:
                print(f"unknown package: {name}", file=sys.stderr)
                return 1
            print(
                f"{info['package']} ({info['kind']}): fanout={info['fanout']} "
                f"(trans_pkgs={info['trans_pkgs']}, app={info['app']}, "
                f"direct_pkgs={info['direct_pkgs']}, trans_swift_files={info['trans_swift_files']})"
            )
            print("  direct:", ", ".join(info["direct_dependents"]) or "(none)")
            indirect = sorted(set(info["trans_dependents"]) - set(info["direct_dependents"]))
            if indirect:
                print("  indirect:", ", ".join(indirect))
        return 0

    if args.kind == "feature":
        allowed = {"feature", "screen"}
    elif args.kind == "screen":
        allowed = {"screen"}
    elif args.kind == "non-hub":
        allowed = {"feature", "screen", "shared", "xpc"}
    else:
        allowed = None

    rows = [
        r for r in data.values()
        if allowed is None or r["kind"] in allowed
    ]
    rows.sort(key=lambda r: (-r["fanout"], -r["trans_swift_files"], r["package"]))
    if args.top > 0:
        rows = rows[: args.top]
    print(format_table(rows))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
