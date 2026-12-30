import random
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    sys.exit("usage: compare.py PATH_TO_ORIGINAL_SWIFT_SOURCES")
PLURAL = Path(sys.argv[1])

DRIVER = r"""
while let line = readLine() {
    let w = line.split(separator: " ")
    let hash = languageHash(w[1])
    print(hash, numberPluralizationForm(hash, Int32(w[2])!).rawValue)
}
"""


def swift_source():
    return "\n".join((PLURAL / name).read_text() for name in ["PluralRule.swift", "NumberPluralization.swift"])


def cases():
    languages = re.findall(r'= "([a-z -]+)"', (PLURAL / "PluralRule.swift").read_text())
    languages = " ".join(languages).split() + ["xx"]
    r = random.Random(4493)
    counts = [-(2**31), 2**31 - 1, -1000000, 1000000, 100000, 1100000, 1000, 20000, 40000, 60000, 80000]
    for n in counts + list(range(-205, 206)) + [r.randrange(-(2**31), 2**31) for _ in range(600)]:
        for language in languages:
            yield f"L {language} {n}"


def main():
    inputs = list(cases())
    data = ("\n".join(inputs) + "\n").encode()
    def run(*cmd):
        return subprocess.check_output(cmd, cwd=HERE, input=data).decode().splitlines()
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "main.swift"
        source.write_text(swift_source() + DRIVER)
        swift = source.with_suffix("")
        subprocess.run(["swiftc", "-O", source, "-o", swift], check=True)
        expected = run(swift)
    actual = run("cargo", "run", "--quiet", "--release", "--example", "compare")
    if len(inputs) != len(expected) or len(inputs) != len(actual):
        sys.exit(f"missing answers: {len(inputs)} inputs, {len(expected)} Swift, {len(actual)} Rust")
    diff = [i for i in range(len(inputs)) if actual[i] != expected[i]]
    for i in diff[:3]:
        print(inputs[i], expected[i], actual[i])
    print(f"{len(inputs)} cases, {len(diff)} differences")
    if diff:
        sys.exit(1)


if __name__ == "__main__":
    main()
