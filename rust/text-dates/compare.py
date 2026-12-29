import base64
import os
import random
import shlex
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
portable = here.parents[1] / "packages/InputView/Sources/ChatInputText/Portable"
driver = r'''
let reference = Date(timeIntervalSinceReferenceDate: 819720000)
let lex = DateLexicon(languages: ["en", "ru"], future: [.days: ["in 2 d"], .months: ["in a month"]])
let dictionaries = try ["en_US", "en_GB", ""].map { id in
    try DateWords(language: "ru", days: ["today":0, "tomorrow":1, "yesterday": -1, "завтра":1], evenings:["tonight":0],
        hours:["hours","часа","часов"], shortHours:["h"], clock:["h"], formats:id.isEmpty ? nil : Locale(identifier:id), lexicon:lex)
}
func pair(_ r: NSRange) -> String { "\(r.location) \(NSMaxRange(r))" }
func captures(_ text: String, _ w: DateWords) -> String {
    let source = text as NSString, all = NSRange(location:0,length:source.length)
    var records = [String(source.length)]
    func period(_ name: String?) -> Int {
        guard let name else { return -1 }
        return lookup(name,in:w.periods,abbreviations:false).flatMap { $0 }.reduce(w.clocks.contains(key(name)) ? 1<<24 : 0) { $0 | (1 << $1) }
    }
    func fields(_ date: String, _ weekday: Int?) -> String {
        for (regex, order) in w.calendar {
            guard let m = regex.firstMatch(in:date,range:NSRange(location:0,length:date.utf16.count)) else { continue }
            var values = [Character:Int]()
            for (i,k) in order.enumerated() where m.range(at:i+1).location != NSNotFound {
                let v = (date as NSString).substring(with:m.range(at:i+1))
                values[k] = Int(v) ?? only(lookup(v,in:w.months,abbreviations:true))
            }
            guard let d = values["d"], let month = values["m"] else { return "-" }
            let flip = String(order) == "dmy" && date.allSatisfy { $0.isNumber || "/-".contains($0) }
            let kind = flip ? (w.monthComesFirst.map { $0 ? "m" : "d" } ?? "?") : "f"
            return "c \(d) \(month) \(values["y"].map(String.init) ?? "-") \(kind) \(weekday.map(String.init) ?? "-")"
        }
        return "-"
    }
    for (kind,regex) in [("D",w.dayFirst),("T",w.timeFirst)] where text.utf8.contains(where:{48...57 ~= $0}) {
        for m in regex.matches(in:text,range:all) {
            func group(_ names: String...) -> String? {
                names.lazy.map { m.range(withName:$0) }.first { $0.location != NSNotFound }.map { source.substring(with:$0).lowercased() }
            }
            let wd = group("weekday","weekdayAfter").flatMap { w.weekdays[key($0)] ?? only(lookup($0,in:w.weekdays,abbreviations:false)) }
            let rel = group("relative").map(key)
            var day = "-", clock = "-"
            if let date = group("dated","calendar") { day = fields(date,wd) }
            else if let rel, let offset = w.relativeDays[rel] {
                let r = m.range(withName:"relative")
                let before = source.substring(to:m.range.location).trimmingCharacters(in:.whitespaces)
                let rest = source.substring(with:m.range).lowercased().dropFirst(r.length)
                if r.location != m.range.location || lookup(rel,in:w.periods,abbreviations:false).isEmpty ||
                    (!(1...4 ~= before.reversed().prefix { $0.isLetter }.count) && !rest.hasPrefix(",")) { day = "r \(offset)" }
            } else if let wd { day = "w \(wd)" }
            if let h = group("hour","hourUnit","hourHalf","hourSpoken") {
                let min = group("minute","minuteGlued","minuteUnit","minuteSpoken") ?? "0"
                let parts = [group("part"),group("halfFirst"),group("suffix","suffixUnit","half","suffixSpoken")].map { String(period($0)) }
                clock = "\(h) \(min) \(group("minute","hourUnit") == nil ? 0 : 1) \(w.evenings.contains(rel ?? "") ? 1 : 0) " + parts.joined(separator:" ")
            }
            let blocked = group("unclear","at") == nil ? [] : ["dated","calendar","unclear","hourSpoken"].map { m.range(withName:$0) }.filter { $0.location != NSNotFound }
            records.append((["\(kind) \(pair(m.range))",day,clock] + blocked.map(pair)).joined(separator:" "))
        }
    }
    for (regex,kind) in lex.relative {
        for m in regex.matches(in:text,range:all) {
            guard let n = Range(m.range(at:1),in:text), let u = Range(m.range(at:m.numberOfRanges-1),in:text),
                let unit = lex.units[text[u].trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:["."]).lowercased()] else { continue }
            let dim = ["2D","3D"].contains(text[n.lowerBound..<u.upperBound].trimmingCharacters(in:["."]))
            let tail = "\(RelativeUnit.allCases.firstIndex(of:unit)!) \(dim ? 1 : 0)"
            switch kind {
            case .digits: records.append("n \(pair(m.range)) \(text[n]) \(tail)")
            case .one: records.append("o \(pair(m.range)) \(tail)")
            case .spelled:
                if let v = only(lookup(String(text[n]),in:lex.numbers,abbreviations:false)) { records.append("s \(pair(m.range)) \(v) \(tail)") }
            }
        }
    }
    for m in lex.nextMonth?.matches(in:text,range:all) ?? [] {
        let d = [1,2].compactMap { Range(m.range(at:$0),in:text) }.first.flatMap { Int(text[$0]) }
        records.append("N \(pair(m.range)) \(d.map(String.init) ?? "-")")
    }
    return records.joined(separator:"|")
}
while let line = readLine() {
    let text = String(decoding:Data(base64Encoded:String(line.dropFirst()))!,as:UTF8.self), w = dictionaries[Int(String(line.prefix(1)))!]
    func dates() -> [ExtractedDate] { extractDates(from:text,referenceDate:reference,words:w) }
    if CommandLine.arguments.count > 1 {
        let n = Int(CommandLine.arguments[1])!
        for _ in 0..<9 {
            var sum = 0
            let a = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<n { sum += dates().count }
            let b = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<n { sum += captures(text,w).utf8.count }
            let c = DispatchTime.now().uptimeNanoseconds
            print(Double(b-a)/Double(n)/1000,Double(c-b)/Double(n)/1000,sum)
        }
    } else {
        let answer = dates().map { item -> String in
            let kind: String
            switch item.format { case .relative: kind = "r"; case .full: kind = "f" }
            return "\(pair(NSRange(item.range))) \(kind) \(item.date.timeIntervalSinceReferenceDate.bitPattern)"
        }
        print(captures(text,w) + " => " + (answer.isEmpty ? "-" : answer.joined(separator:"|")))
    }
}
'''

def cases():
    rng = random.Random(4493)
    pick = rng.choice
    for s in ["", "٣ أيام", "in ٢ hours", "2D 3D 2d", "in two hours", "next month on the 31",
              "9" * 400 + " months", "in " + "9" * 400 + " hours", "in 1,25 days", "in a month",
              "3/4/27 18:30", "tomorrow at 9 am, 30 minutes", "25 декабря в 18:30", "tomorrow at 12 pm",
              "in 5 minutes\r\n25.12 14:50", "Friday at 6 pm", "Monday 25 December 2026 18:30",
              "2028-02-29 12:45", "2027-02-29 12:45", "12/27 at 10:00", "12/27/26 at 10:00",
              "Wednesday at 12:00", "Wednesday at 12:01", "22 November 12:00", "22 November 12:01",
              "tomorrow at 9 h 2", "tomorrow 9 hours 30", "tomorrow at 18 h 30 min", "in 0.00000000001 seconds",
              "tonight at 6 am", "tonight at 6 pm", "tomorrow morning at 5 pm", "tomorrow afternoon at 3",
              "in 1.5 months", "in 0,49 months", "in 1000001 months", "in ０ hours", "in ٢.٥ days",
              "11/22/26 12:00", "tonight at 6", "5 minutes ago", "18:30 tomorrow", "in 3.5 months"]:
        for i in range(3):
            yield i, s
    for s in ["tomorrow at ", "1.1.1.", "Friday, ", "9        ", "12月27日", "1/2/", "👩‍💻"]:
        yield 0, s * (40000 // len(s)) + "\r\n25.12 10:00"
    for sep in [".", ",", "/", "-", ":", " ", "@"]:
        for mark in ["\r\n", "\u200d", "\u0301", "١", "👩‍💻"]:
            for token in [sep+mark, mark+sep]:
                yield 0, f"3{token}4{sep}27 18{token}30, in 4{token}5 hours"
    edges = ["", " ", "👩‍💻 ", "عربي ", "עברית ", "\u200d", "\u0301", "\r\n", "a", "@", "١", "１", "€", " - ", "."]
    for i in range(200000):
        d, m, y = rng.randrange(33), rng.randrange(15), rng.randrange(100)
        t = f"{rng.randrange(26)}:{rng.randrange(63):02}"
        day = pick([f"{d}/{m}/{y:02}", f"{d}.{m}.{y:02}", f"{d}-{m}-20{y:02}", f"{m}/{d}", f"20{y:02}-{m:02}-{d:02}",
                    f"{d} December", f"Dec {d}, 20{y:02}", "Wednesday", "Friday", "today", "tomorrow", "завтра", "tonight"])
        clock = pick([t, t+" pm", f"{d} am", f"{d} h", f"{d} in the morning", f"{d} часа", t+" UTC"])
        duration = pick(["in ", "", "через "]) + pick([str(d), f"{d},{m}", "two", "٣", "3.5"]) + pick([" days", " hours", "h", " минут", " months", "D", " weeks", " seconds ago"])
        value = pick([day+" at "+clock, day+" "+t, clock+" on "+day, duration, duration+"; "+day+" "+t, day+" "+clock+"; "+duration])
        if i % 4 == 0:
            at = rng.randrange(len(value)+1)
            value = value[:at] + pick(edges) + value[at:]
        yield i % 3, pick(edges) + value + pick(edges)

def encode(i, text):
    return str(i) + base64.b64encode(text.encode()).decode() + "\n"

os.chdir(here)
os.environ["TZ"] = "UTC"
prefix = shlex.split(os.getenv("RUNNER", ""))
subprocess.run(["cargo", "build", "--release", "--example", "compare", "-p", "telegram-text-dates"], check=True)
rust = prefix + [str(Path(os.getenv("CARGO_TARGET_DIR", here.parent / "target")).resolve() / "release/examples/compare")]
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    source = "".join((portable / name).read_text() for name in ["DateExtraction.swift", "DateWithTime.swift"])
    main.write_text(source.replace("#if canImport(Darwin)", "#if false") + driver)
    swift = str(main.with_suffix(""))
    subprocess.run(["swiftc", "-O", str(main), "-o", swift], check=True)
    def run(cmd, data):
        return subprocess.check_output(cmd, input=data, text=True).splitlines()
    if "--bench" in sys.argv:
        for count, rounds in [(1, 200), (128, 3)]:
            data = encode(0, "See you tomorrow at 18:30. " * count)
            case = run(prefix + [swift], data)[0].split(" => ")[0]
            rows = run(prefix + [swift, str(rounds)], data)
            times = [[float(row.split()[i]) for row in rows] for i in range(2)]
            times.append(list(map(float, run(rust + [str(rounds*100)], (case+"\n")*9))))
            for name, values in zip(["Swift", "Swift captures with serialization", "Rust resolution"], times):
                print(count, name, "min/median us", min(values), statistics.median(values))
    else:
        samples = list(cases())
        records = run(prefix + [swift], "".join(encode(*s) for s in samples))
        if len(samples) != len(records):
            raise SystemExit(f"expected {len(samples)} Swift records, got {len(records)}")
        answers = run(rust, "".join(s.split(" => ")[0]+"\n" for s in records))
        if len(samples) != len(answers):
            raise SystemExit(f"expected {len(samples)} Rust replies, got {len(answers)}")
        bad = [i for i, (s, a) in enumerate(zip(records, answers)) if s.split(" => ")[1] != a]
        for i in bad[:5]:
            print(i, samples[i][1][:120], records[i][:500], answers[i][:500])
        print(len(samples), "cases,", len(bad), "differences")
        if bad:
            sys.exit(1)
        if "--record" in sys.argv:
            fixtures = list(dict.fromkeys(r for r in records if "|" in r))
            Path("tests/swift.txt").write_text("\n".join(fixtures[:400])+"\n")
