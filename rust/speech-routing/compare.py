#!/usr/bin/env python3
"""Runs the Swift speech routing of loom beside the crate on the same inputs and compares the answers."""
import argparse
import json
import math
import random
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SOURCES = ROOT / "packages/OnDeviceSpeech/Sources/SpeechRoutingCore"

DRIVER = r'''
import Foundation

func shown(_ route: SpeechRoute?) -> String {
    guard let route else { return "-" }
    let variants = route.variants.map { "\($0.key)=\($0.value)" }.sorted()
    return "\(route.key)|\(route.candidates.joined(separator: ","))|\(route.languages.joined(separator: ","))|\(variants.joined(separator: ","))"
}

func script(_ language: String) -> String {
    Locale.Language(identifier: language).maximalIdentifier.split(separator: "-").dropFirst().first(where: { $0.count == 4 })?.lowercased() ?? ""
}

while let line = readLine() {
    var words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)[...]
    func word() -> String { words.removeFirst() }
    func text() -> String { let value = word(); return value == "~" ? "" : value }
    func count() -> Int { Int(word())! }
    func list() -> [String] { (0 ..< count()).map { _ in text() } }
    func flag() -> Bool { word() == "1" }
    func single() -> Float { Float(bitPattern: UInt32(word(), radix: 16)!) }
    func double() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
    func maybe() -> Double? { let value = word(); return value == "~" ? nil : Double(bitPattern: UInt64(value, radix: 16)!) }
    func probabilities() -> [String: Float] {
        var result: [String: Float] = [:]
        for _ in 0 ..< count() { let name = text(); result[name] = single() }
        return result
    }
    func pairs() -> [String: String] {
        var result: [String: String] = [:]
        for _ in 0 ..< count() { let key = text(); result[key] = text() }
        return result
    }
    switch word() {
    case "S": print(script(text()))
    case "V":
        let minimumWord = word()
        let minimum: Float? = minimumWord == "~" ? nil : Float(bitPattern: UInt32(minimumWord, radix: 16)!)
        let previous = word()
        let seconds = double()
        let verdict = SpeechLanguageVerdict(probabilities: probabilities(), speechSeconds: seconds)
        print(verdict.language(minimum: minimum, previous: previous == "~" ? nil : previous) ?? "-")
    case "L":
        let codes = list()
        let one = codes.map { speechLanguageCode($0) ?? "-" }.joined(separator: ",")
        print("\(one);\(SpeechLanguageCodes.labels(codes)?.joined(separator: ",") ?? "-")")
    case "O":
        let language = text()
        _ = text()
        let codes = list(), variants = pairs()
        print("\(SpeechLanguageCodes.ordered(language, in: codes).joined(separator: ","));\(SpeechLanguageCodes.resolve([language], in: codes, variants: variants).joined(separator: ","))")
    case "P":
        let samples = (0 ..< count()).map { _ in single() }
        let kept = SpeechLanguageVerdict.speechOnly(samples)
        let hash = kept.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.bitPattern)) &* 0x0100_0000_01b3 }
        print("\(kept.count) \(String(hash, radix: 16))")
    case "Q":
        let pattern = word(), cut = count()
        var samples: [Float] = []
        for frame in pattern {
            let loud: Float = frame == "l" ? 0.5 : 0.001
            samples += (0 ..< 480).map { $0 % 2 == 0 ? loud : -loud }
        }
        samples.removeLast(min(cut, samples.count))
        let kept = SpeechLanguageVerdict.speechOnly(samples)
        let hash = kept.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.bitPattern)) &* 0x0100_0000_01b3 }
        print("\(kept.count) \(String(hash, radix: 16))")
    case "D":
        let a = flag(), b = flag(), c = flag(), d = flag(), e = flag()
        let download = SpeechModelPolicy.allowsDownload(connected: a, wifi: b, autoDownload: c, replacingInstalled: d, explicit: e)
        let since = maybe(), process = maybe(), age = double()
        let refresh = SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: since, elapsedInProcess: process, cachedAge: age, available: a, appUpdated: b, requested: c)
        print("\(download ? 1 : 0)\(refresh ? 1 : 0)")
    case "R":
        var groups: [String: [String]] = [:]
        for _ in 0 ..< count() { let key = text(); groups[key] = list() }
        let installed = Set(list())
        let routing = SpeechRouting(groups: groups, installed: installed, variants: pairs())
        var current = routing.starting(candidates: [], fallback: true) ?? SpeechRoute(key: "", candidates: [], languages: [], variants: [:])
        var captions = CaptionLanguageSelection()
        var out = shown(current)
        while !words.isEmpty {
            let route: SpeechRoute?
            switch word() {
            case "s": let fallback = flag(); route = routing.starting(candidates: list(), fallback: fallback)
            case "c": route = routing.captionRoute(language: text())
            case "a": route = routing.startingCaptions(list())
            case "f": let language = text(); route = routing.route(for: language, current: current, sure: flag())
            case "q": let live = flag(); route = routing.route(among: probabilities(), current: current, live: live)
            case "k":
                let remembered = word()
                let seconds = double()
                let verdict = SpeechLanguageVerdict(probabilities: probabilities(), speechSeconds: seconds)
                let sure = flag()
                route = captions.route(verdict, remembered: remembered == "~" ? nil : remembered, current: current) { routing.route(for: $0, current: $1, sure: sure) }
            default: fatalError()
            }
            out += ";\(shown(route))"
            if let route { current = route }
        }
        print(out)
    default: fatalError()
    }
}
'''

LANGUAGES = ["en", "de", "fr", "no", "uz", "sr", "zh", "ru", "es", "other", "nospeech"]
CODES = ["en", "EN", "en-US", "en_GB", "nb-NO", "nn_NO", "uz-Latn", "uz-Cyrl", "UZ-LATN", "sr-Latn", "sr", "zh-Hans", "zh_Hant",
         "de-DE", "-en", "en-", "en--US", "e", "engl", "12", "en-!", "", "yue", "fil"]
KEYS = ["a", "b", "c", "whisper", "tiny", "Big"]


def s(value):
    return value if value else "~"


def words_of(values):
    return [str(len(values))] + [s(value) for value in values]


def f32(value):
    return "%x" % struct.unpack("<I", struct.pack("<f", value))[0]


def f64(value):
    return "%x" % struct.unpack("<Q", struct.pack("<d", value))[0]


def probabilities(rng):
    names = rng.sample(LANGUAGES, rng.choice([0, 1, 2, 3, 4, 6]))
    words = [str(len(names))]
    for name in names:
        value = rng.choice([0.05, 0.1, 0.2, 0.3, 0.5, 0.6, 0.75, 0.8, 0.85, 0.9, 1.0, rng.random(), rng.random() / 3])
        words += [name, f32(value)]
    return words


def seconds(rng):
    return f64(rng.choice([0.0, 0.5, 1.0, 1.9999, 2.0, 5.0, 9.99, 10.0, 30.0, rng.random() * 12, rng.random() * 60]))


def routing_case(rng):
    keys = rng.sample(KEYS, rng.randrange(0, 5))
    words = ["R", str(len(keys))]
    for key in keys:
        words += [key] + words_of(rng.sample(LANGUAGES[:9], rng.randrange(0, 4)))
    words += words_of(rng.sample(KEYS, rng.randrange(0, 3)))
    variants = {rng.choice(LANGUAGES[:6]): rng.choice(CODES[:10]) for _ in range(rng.randrange(0, 3))}
    words.append(str(len(variants)))
    for key, value in variants.items():
        words += [key, s(value)]
    for _ in range(rng.randrange(1, 14)):
        kind = rng.choice("scafqkkk")
        words.append(kind)
        if kind == "s":
            words += [str(rng.randrange(2))] + words_of([rng.choice(CODES) for _ in range(rng.randrange(0, 4))])
        elif kind == "c":
            words.append(s(rng.choice(CODES)))
        elif kind == "a":
            words += words_of([rng.choice(CODES) for _ in range(rng.randrange(0, 4))])
        elif kind == "f":
            words += [rng.choice(LANGUAGES + ["xx"]), str(rng.randrange(2))]
        elif kind == "q":
            words += [str(rng.randrange(2))] + probabilities(rng)
        else:
            words += [rng.choice(["~", "~"] + LANGUAGES), seconds(rng)] + probabilities(rng) + [str(rng.randrange(2))]
    return " ".join(words)


def samples(rng):
    pcm = []
    for _ in range(rng.randrange(0, 40)):
        loud = rng.choice([0.0, 1e-6, 0.001, 0.01, 0.2, 1.0])
        pcm += [rng.uniform(-loud, loud) for _ in range(rng.choice([480, 480, 480, 1, 100, 479]))]
    return " ".join(["P", str(len(pcm))] + [f32(value) for value in pcm])


def pattern(rng):
    runs = [rng.choice("lq") * rng.choice([1, 1, 2, 7, 8, 14, 15, 16, 20, 30]) for _ in range(rng.randrange(1, 6))]
    return " ".join(["Q", "".join(runs), str(rng.choice([0, 0, 1, 100, 479]))])


def case(rng, scripts):
    kind = rng.random()
    if kind < 0.45:
        return routing_case(rng)
    if kind < 0.7:
        minimum = rng.choice(["~", "~", "~", f32(0.5), f32(0.9), f32(float("nan"))])
        return " ".join(["V", minimum, rng.choice(["~", "~"] + LANGUAGES), seconds(rng)] + probabilities(rng))
    if kind < 0.8:
        return " ".join(["L"] + words_of([rng.choice(CODES) for _ in range(rng.randrange(0, 6))]))
    if kind < 0.9:
        language = rng.choice(list(scripts))
        codes = [rng.choice(CODES) for _ in range(rng.randrange(0, 8))]
        words = ["O", language, s(scripts[language])] + words_of(codes)
        if rng.random() < 0.5:
            words += ["1", language, rng.choice(CODES[:14])]
        else:
            words.append("0")
        return " ".join(words)
    if kind < 0.91:
        return samples(rng) if rng.random() < 0.5 else pattern(rng)
    flags = [str(rng.randrange(2)) for _ in range(5)]
    moments = [rng.choice(["~", f64(rng.choice([0, 59, 60, 3599, 3600, 86399, 86400, -1, float("nan"), float("inf")]))])
               for _ in range(2)]
    return " ".join(["D"] + flags + moments + [f64(rng.choice([0, 3599, 3600, 86400, 1e9]))])


def swift_program(work):
    library = ROOT / "rust/app/build"
    if not library.is_dir():
        sys.exit("Build TelegramRust first with rust/app/build.sh from the repository root.")
    package = work / "swift"
    sources = package / "Sources/reference"
    sources.mkdir(parents=True, exist_ok=True)
    for name in ("SpeechRouting.swift", "SpeechModelPolicy.swift"):
        shutil.copyfile(SOURCES / name, sources / name)
    (sources / "main.swift").write_text(DRIVER, encoding="utf-8")
    rust = json.dumps((ROOT / "packages/TelegramRust").as_posix(), ensure_ascii=False)
    (package / "Package.swift").write_text(f"""// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Reference", platforms: [.macOS(.v13)], dependencies: [
    .package(name: "TelegramRust", path: {rust})
], targets: [
    .executableTarget(name: "reference", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")])
])
""", encoding="utf-8")
    command = ["swift", "build", "-c", "release"]
    if sys.platform == "darwin":
        command += ["-Xlinker", "-rpath", "-Xlinker", str(library)]
    subprocess.run(command, cwd=package, check=True)
    directory = subprocess.check_output(command + ["--show-bin-path"], cwd=package, text=True).strip()
    return Path(directory) / ("reference.exe" if sys.platform == "win32" else "reference")


def answers(program, lines):
    run = subprocess.run([program], input="".join(line + "\n" for line in lines), capture_output=True,
                         text=True, check=True, timeout=600)
    return run.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--work", type=Path)
    args = parser.parse_args()
    work = args.work or Path(tempfile.mkdtemp())
    work.mkdir(parents=True, exist_ok=True)
    target = work / "target"
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", HERE / "Cargo.toml",
                    "--target-dir", target, "--example", "compare"], check=True)
    swift = swift_program(work)
    names = LANGUAGES[:9] + ["yue", "fil"]
    scripts = dict(zip(names, answers(swift, ["S " + name for name in names])))
    rng = random.Random(args.seed)
    total = 0
    for start in range(0, args.count, 5000):
        cases = [case(rng, scripts) for _ in range(min(5000, args.count - start))]
        rust = answers(target / "release/examples/compare", cases)
        expected = answers(swift, cases)
        if len(rust) != len(cases) or len(expected) != len(cases):
            sys.exit("answer count differs")
        for line, reply, wanted in zip(cases, rust, expected):
            if reply != wanted:
                sys.exit(f"mismatch\ncase {line[:2000]}\nrust  {reply[:600]}\nswift {wanted[:600]}")
        total += len(cases)
    print(f"seed {args.seed}: {total} cases, 0 differences")


if __name__ == "__main__":
    main()
