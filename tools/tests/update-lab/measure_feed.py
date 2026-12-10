import json
from pathlib import Path
import subprocess
import tempfile

from build import declaration, framework_path, ROOT, UPDATER


with tempfile.TemporaryDirectory(prefix="feed-budget-") as temporary:
    folder = Path(temporary)
    tool = folder / "sign"
    subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", str(folder / "modules"), str(ROOT / "buildbox/ed25519-sign.swift"), "-o", str(tool)], check=True)
    public = subprocess.check_output([str(tool), "generate", str(folder / "key")], text=True).strip()
    feed = folder / "feed.xml"
    item = '<item><title>Update</title><description>Release notes &amp; improvements</description><enclosure url="https://example.invalid/update.zip" sparkle:version="101" length="1000"/></item>'
    feed.write_text('<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>' + item * 20 + '</channel></rss>')
    subprocess.run([str(tool), "sign-feed", str(feed), str(folder / "key")], check=True)
    source = (ROOT / UPDATER).read_text()
    output = {"feed_bytes": feed.stat().st_size, "samples_per_path": 200}
    for role, version in [("baseline", "1.21.0"), ("candidate", "2.10.1")]:
        main = folder / "main.swift"
        helpers = ""
        if role == "candidate":
            patterns = [r"^enum SignedUpdateFeed \{", r"^@objc private protocol UpdateAppcastFactory", r"^enum UpdateAppcast ", r"^extension SUAppcastItem", r"^func plainUpdateText\("]
            helpers = "import CryptoKit\n" + "\n".join(declaration(source, pattern) for pattern in patterns)
        parsing = '''let appcast = SUAppcast()
            var error: NSError?
            _ = appcast.parseAppcastItems(fromXMLData: data, error: &error)
            precondition(error == nil && appcast.items?.count == 20)''' if role == "baseline" else '''let content = SignedUpdateFeed.content(data, publicKey: key)!
            precondition(UpdateAppcast.parse(content, hostVersion: "100")?.items.count == 20)'''
        main.write_text('import Cocoa\nimport Sparkle\n' + helpers + '''
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let key = CommandLine.arguments[2]
var samples = [Double]()
for index in 0 ..< 240 {
    let started = DispatchTime.now().uptimeNanoseconds
    autoreleasepool {
''' + parsing + '''
    }
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
    if index >= 40 { samples.append(elapsed) }
}
let sorted = samples.sorted()
let output = try JSONSerialization.data(withJSONObject: ["median_ms": sorted[100], "p95_ms": sorted[190]], options: [.sortedKeys])
FileHandle.standardOutput.write(output)
''')
        framework = framework_path(version=version)
        binary = folder / ("measure-" + role)
        subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(folder / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(main), "-o", str(binary)], check=True)
        output[role] = json.loads(subprocess.check_output([str(binary), str(feed), public]))
    print(json.dumps(output, indent=2, sort_keys=True))
    if output["candidate"]["p95_ms"] > output["baseline"]["p95_ms"] * 1.15 + 250:
        raise SystemExit("authenticated feed exceeded baseline + 15% + 250 ms")
