import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
RULES = HERE.parents[1] / "packages/TelegramCallsCore/Sources/CallRules"
source = r'''
import Foundation
public typealias CallId = Int
public typealias EnginePeer = Int
public typealias MessageId = Int
public enum CallSessionError: Equatable { case disconnected, other }
public enum End: Equatable { case busy, hungUp, missed, switchedToConference }
public enum CallSessionTerminationReason: Equatable { case ended(End), error(CallSessionError) }
public struct Options: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    static let reportRating = Self(rawValue: 1)
}
public enum CallSessionState {
    case ringing, accepting, requesting(Bool), switchedToConference
    case active(Int, Int, Data, Int, Int, Int, Int, Int, Int)
    case dropping(CallSessionTerminationReason), terminated(CallId?, CallSessionTerminationReason, Options)
}
'''
for name in ["CallState", "CallRemoval", "CallTermination", "CallSessionTerminationReason"]:
    source += (RULES / (name + ".swift")).read_text().replace("import Postbox", "").replace("import TelegramCore", "") + "\n"

source += r'''
let reasons:[CallSessionTerminationReason] = [.ended(.busy),.ended(.hungUp),.ended(.missed),.ended(.switchedToConference),.error(.disconnected),.error(.other)]
let contexts:[OngoingCallContextState.State?] = [nil,.initializing,.connected,.reconnecting,.failed]
let key = Data([42])
let owner = NSObject(), other = NSObject()
func session(_ i:Int, _ reason:CallSessionTerminationReason, _ flags:Int)->CallSessionState {
    switch i {
    case 0: return .ringing
    case 1: return .accepting
    case 2,3: return .requesting(i == 3)
    case 4: return .active(0,0,key,0,0,0,0,0,0)
    case 5: return .dropping(reason)
    case 6: return .terminated(flags&1 == 0 ? nil:3, reason, flags&2 == 0 ? []:.reportRating)
    default: return .switchedToConference
    }
}
func answer(_ i:Int) -> String {
    let flags = i/2160, reason = reasons[i/360%6], prev = i/8%9
    let previous = prev == 8 ? nil:session(prev,reason,flags)
    let next = session(i%8,reason,flags)
    let step = CallStep(from:previous,to:next,engine:contexts[i/72%5],reception:3,startedAt:7,hangUpRequested:flags&4 != 0)
    let display = step.state ?? .waiting
    let code:Int
    switch display {
    case .waiting: code = 0
    case .ringing: code = 1
    case .requesting(let rings): code = rings ? 3:2
    case .connecting(let data): code = data == key ? 5:4
    case .active: code = 6
    case .reconnecting: code = 7
    case .terminating(let r): code = r == reason ? 8:99
    case .terminated(_,let r,let rate): code = r == reason ? (rate ? 10:9):99
    }
    let context = flags&8 != 0, outgoing = flags&16 != 0
    let sound = callTone(for:display,isReconnecting:flags&32 != 0,previous:previous,hasCallContext:context,isOutgoing:outgoing,isAcceptingIncomingConference:flags&64 != 0)?.sound
    let outcome = callTerminationOutcome(next)
    let keep = callSlot(flags&1 == 0 ? owner:other,removing:owner) != nil
    let bits = [step.losesConnection,step.isOver,step.becomesRemovable,hangUpMakesCallRemovable(previous,isOutgoing:outgoing,hasCallContext:context),outcome != nil,outcome?.error != nil,outcome?.ratingCallId != nil,keep]
    return "\(code) \(step.engine) " + bits.map{$0 ? "1":"0"}.joined() + " " + (sound.map{"\($0.0).\($0.1) \($0.2)"} ?? "-")
}
if CommandLine.arguments.count > 1 {
    let states = (0..<8).map { session($0,reasons[1],3) }
    for count in [8,1024] {
        let loops = 524288/count
        var times = [Double](), sum = 0
        for _ in 0..<11 {
            let start = DispatchTime.now().uptimeNanoseconds
            for j in 0..<loops {
                for i in 0..<count {
                    let step = CallStep(from:states[(i+j)%8],to:states[(i+j+1)%8],engine:.connected,reception:3,startedAt:7,hangUpRequested:false)
                    if step.isOver { sum += 1 }
                    if step.engine == .start { sum += 2 }
                }
            }
            times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(loops))
        }
        print(count,times.sorted()[5],sum)
    }
} else { for i in 0..<276480 { print(answer(i)) } }
'''


def main(folder):
    swift = folder / "swift"
    (folder / "main.swift").write_text(source)
    subprocess.run(["swiftc", "-package-name", "Calls", "-O", folder / "main.swift", "-o", swift], check=True)
    rust = ["cargo", "run", "--quiet", "--release", "--example", "calls", "--"]
    if "--bench" in sys.argv:
        for program in ([swift], rust):
            subprocess.run([*program, "bench"], cwd=HERE, check=True)
        return
    def answers(program):
        return subprocess.check_output(program, cwd=HERE, text=True).splitlines()
    expected, actual = answers([swift]), answers(rust)
    if len(expected) != 276480 or len(actual) != 276480:
        sys.exit(f"expected 276480 replies each, got Swift {len(expected)} and Rust {len(actual)}")
    differences = sum(x != y for x, y in zip(expected, actual, strict=True))
    print(len(expected), "cases,", differences, "differences")
    if differences:
        sys.exit(1)
    if "--record" in sys.argv:
        (HERE / "tests/swift.txt").write_text("".join(f"{i} {expected[i]}\n" for i in range(0, len(expected), 691)))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp))
