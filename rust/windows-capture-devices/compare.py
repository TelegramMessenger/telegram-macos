from pathlib import Path
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
package = here.parents[1] / "packages/PlatformServices"
src = package / "Sources/PlatformWindows"
types = (src / "WindowsCaptureDevices.swift").read_text()
# The current app source delegates the registry results to Rust.  Keep the
# independent Swift oracle from the parent revision for this crate comparison.
try:
    source = subprocess.check_output(
        ["git", "show", "HEAD^:packages/PlatformServices/Sources/PlatformWindows/WindowsRegistryCaptureSource.swift"],
        text=True,
    )
except subprocess.CalledProcessError:
    source = (src / "WindowsRegistryCaptureSource.swift").read_text()
tests = (package / "Tests/PlatformWindowsTests/WindowsRegistryCaptureSourceTests.swift").read_text()

swift = "import Dispatch\nimport Foundation\n"
swift += types[types.index("public enum WindowsAudioFlow"):types.index("public protocol WindowsCaptureSource")]
swift += source[source.index("public protocol WindowsCaptureRegistry"):source.index("    public convenience init")].replace(": WindowsCaptureSource {", " {")
swift += source[source.index("    public func audioEndpoints"):source.index("    public func observeDeviceChanges")]
private_start = source.index("    private func", source.index("    public func audioEndpoints"))
swift += source[private_start:source.index("private final class EmptyWindowsCaptureRegistry")]
swift += tests[tests.index("private final class FakeWindowsCaptureRegistry"):tests.index("final class WindowsRegistryCaptureSourceTests")]
swift += tests[tests.index("    private let renderRoot"):tests.index("    func testListsOnlyActiveAudioEndpoints")]
swift += r"""
typealias Source = WindowsRegistryCaptureSource
let text = [""," \t\r\n","@lib;Device","@a;b;  ","@file; Last\u{7f}","@file;\u{301}Hi",
    "@\u{301}file;x","\u{200b}Text\u{200b}","שמש","👩🏿‍🚀","Café","Cafe\u{301}","\0A\r\nB\0","A USB","аудио","\u{a0}Mic \u{a0}"]
let names = ["Alpha","Beta","Gamma","Studio","Studio","Digital sound recording device123456"]
let keys = ["{12345678-ABCD-4321-ACDE-1234567890AB}","{12345678-ABCD-4321-ACDE-1234567890AZ}"," {12345678-abcd-4321-acde-1234567890ab} ","{１２３４５６７８-ＡＢＣＤ-4321-ACDE-1234567890AB}","{12345678-abcd-4321-acde-1234567890ab","{12345678-abcd--321-acde-1234567890ab}","{12345678-abcd-4321-acde-1234567890a\u{301}b}",""]
let paths = ["","usb#0","USB#1#{class}",#"\\?\USB#7"#,"##?#Other","Virtual","virtual","  ","Café","Cafe\u{301}","#{x}"]
func key(_ i:Int) -> String { "{12345678-ABCD-4321-ACDE-1234567890A\(i)}" }
func answer(_ seed:Int) -> String {
    var state = UInt64(seed)
    func roll(_ n:Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state >> 32) % n
    }
    func pick(_ a:[String]) -> String { a[roll(a.count)] }
    switch seed % 5 {
    case 0:
        var words = [1500+roll(8600),roll(14),roll(7),roll(33),roll(26),roll(62),roll(62),roll(1020)]
        let n = [0,7,8,8,15,16,16,16,17][roll(9)]
        if n == 8 { words[3] = roll(65536) }
        var data = Data(words.flatMap { [UInt8(truncatingIfNeeded:$0),UInt8($0>>8)] })
        data.count = n
        return String(Source.roleTimestamp(data))
    case 1:
        let rate = [0,7999,8000,44100,48000,768000,768001,4294967295,roll(1000000)][roll(9)]
        var data = makeFormatBlob(sampleRate:UInt32(rate))
        if roll(5) == 0 { data[0] = 0 }
        data.count = roll(25)
        let id = Source.normalizedGUID(pick(keys)) ?? ""
        return String(Source.parseDeviceFormatSampleRate(data) ?? 0) + "|" + id
    case 2:
        return Source.audioFriendlyName(explicit:pick(text),description:pick(text),adapter:pick(["","usb","HDMI"]),fallback:"fallback")
    case 3:
        let registry = FakeWindowsCaptureRegistry(), capture = roll(2) != 0
        for i in 0..<roll(8) {
            let path = (capture ? captureRoot : renderRoot) + "\\" + key(i)
            addAudioEndpoint(to:registry,capture:capture,guid:key(i),state:[1,1,1,4,0x10000001][roll(5)],explicitName:pick(names))
            for j in 0..<3 { registry.setBinary(Data([UInt8(roll(3)),0,0,0,0,0,0,0]),for:"Role:\(j)",at:path) }
            for j in 0..<3 { registry.setDWord(UInt32(roll(3)),for:"Level:\(j)",at:path) }
        }
        let mode = roll(5), id = "{0.0.\(capture ? 1 : 0).00000000}." + key(roll(8))
        let wave = pick(["Alpha","Studio","Unknown","Digital sound recording device ","Digital sound recording device1"])
        if mode < 2 { registry.setCallDefault(mode == 0 ? id : "坏",capture:capture) }
        if mode < 4 { registry.setDefaultWaveName(wave,capture:capture) }
        let list = Source(registry:registry).endpointsForCalls(capture ? .capture : .render)
        return ([list.preferredID ?? ""] + list.endpoints.map { $0.id+"="+$0.name }).joined(separator:"|")
    default:
        let registry = FakeWindowsCaptureRegistry()
        for i in 0..<4 {
            let root = i < 2 ? videoCameraClass : videoClass, key = "##?#USB#\(i)#{class}", path = root+"\\"+key
            registry.addSubkey(key,under:root)
            registry.setString("USB\\\(roll(3))",for:"DeviceInstance",at:path)
            let linked = roll(4), name = pick(names)
            for ref in ["a","b"] {
                registry.addSubkey(ref,under:path)
                let sub = path+"\\"+ref
                if linked & (ref == "a" ? 1 : 2) != 0 { registry.setDWord(1,for:"Linked",at:sub+"\\Control") }
                registry.setString(ref == "a" ? name : "@lib;Beta",for:"FriendlyName",at:ref == "a" ? sub : sub+"\\Device Parameters")
            }
        }
        for key in ["A","B","C","D"] {
            registry.addSubkey(key,under:directShowCameras)
            let path = directShowCameras+"\\"+key
            registry.setString(pick(names),for:"FriendlyName",at:path)
            registry.setString(pick(paths),for:"DevicePath",at:path)
        }
        return Source(registry:registry).cameras().map { $0.link+"="+$0.name }.joined(separator:"|")
    }
}
if let arg = CommandLine.arguments.dropFirst().first, let n = Int(arg) {
    let rows = (0..<n).map { String(format:"{12345678-ABCD-4321-ACDE-1234567890%02d}",$0) }
    let data = Data([1,0,0,0,0,0,0,0]), blob = makeFormatBlob(sampleRate:48000)
    let start = DispatchTime.now().uptimeNanoseconds
    var sum:UInt64 = 0
    for _ in 0..<(20000/n) {
        for raw in rows {
            let name = Source.audioFriendlyName(explicit:nil,description:"@device;Monitor",adapter:"HDMI",fallback:Source.normalizedGUID(raw)!)
            sum += Source.roleTimestamp(data)+UInt64(Source.parseDeviceFormatSampleRate(blob)!)+UInt64(name.utf8.count)
        }
    }
    print(n,sum,Double(DispatchTime.now().uptimeNanoseconds-start)/1e6/Double(20000/n))
} else {
    for seed in 0..<200000 { print("\(seed)|"+answer(seed)) }
}
"""


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "main.swift"
        path.write_text(swift)
        subprocess.run(["swiftc", "-O", path, "-o", path.with_suffix("")], check=True)
        reference = subprocess.check_output([path.with_suffix("")]).splitlines()
    actual = subprocess.check_output(["cargo", "run", "--release", "--example", "compare"], cwd=here).splitlines()
    assert len(reference) == len(actual) == 200000
    diff = [(a, b) for a, b in zip(reference, actual) if a != b]
    print(f"{len(actual)} cases, {len(diff)} differences")
    if diff:
        sys.exit(str(diff[:5]))
    if "--record" in sys.argv:
        (here / "tests/swift.txt").write_bytes(b"\n".join(reference[::499]) + b"\n")
