from pathlib import Path
from subprocess import check_call, check_output
from tempfile import TemporaryDirectory

here = Path(__file__).resolve().parent
reference_revision = "a2f3d936899250dec11c95b74662848cf4fd59e2"
reference_path = "packages/MediaRecorder/Sources/VideoMessageRules/VideoMessageMachine.swift"
swift = r'''
import Foundation
typealias M = VideoMessageMachine
let phases:[M.Phase] = [.idle,.starting,.recording,.pausing,.paused,.stopping,.finished,.stopped,.failed]
let paths=["a","b","é","e\u{301}","👩‍👩‍👧‍👦","עברית","\r\n",""]
let times:[Double]=[0,-0.0,0.499,0.5,1,2,59.5,60,61,.nan,.infinity,-.infinity,-1,.greatestFiniteMagnitude]
func bits(_ v:Double)->String{String(v.bitPattern)}
func phase(_ p:M.Phase)->String{String(phases.firstIndex(of:p)!)}
func effect(_ e:M.Effect)->String{
    switch e {
    case .openCapture:return "o"
    case .closeCapture:return "c"
    case .begin(let p):return "b"+p
    case .end:return "e"
    case let .join(id,ps,r,p):
        let bounds=r.map{bits($0.lowerBound)+","+bits($0.upperBound)} ?? "-"
        return ["j\(id)",ps.joined(separator:","),bounds,p].joined(separator:":")
    case .abandonJoin:return "a"
    case .publish(let p):return "p"+phase(p)
    case let .notStored(s,sent):return "n"+(s.map(bits) ?? "-")+(sent ? "y":"n")
    case .remove(let ps):return "r"+ps.joined(separator:",")
    }
}
func answer(_ i:Int)->String{
    var m=M(path:"a"), state=UInt64(i+1), last=0, events=""
    func next(_ count:Int)->Int{
        state=state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state>>33)%count
    }
    let steps:[M.Event]=[.start,.ready,.prepared,.elapsed(1),.pause,.ended(seconds:1),.resume(path:"b"),.prepared,.pause,.ended(seconds:1),.joined(1,.init(path:"ab",seconds:2)),.trim(0..<1,path:"t"),.joined(2,.init(path:"t",seconds:1))]
    let prefix=i%14
    for j in 0..<(prefix+1+next(16)){
        let p=paths[next(paths.count)],s=times[next(times.count)]
        let e:M.Event
        if j<prefix{e=steps[j]}else{
            switch next(17){
            case 0:e = .start
            case 1:e = .ready
            case 2:e = .prepared
            case 3,4:e = .elapsed(s)
            case 5,6:e = .ended(seconds:s)
            case 7:e = .joined(last,M.Take(path:p,seconds:s))
            case 8:e = .joined(next(4),nil)
            case 9:e = .pause
            case 10:e = .resume(path:p)
            case 11:e = .trim(0..<Double(next(4)),path:p)
            case 12:e = .stop
            case 13:e = .cancel
            case 14:e = .deviceLost
            case 15:e = .failure
            default:e = .joined(last,nil)
            }
        }
        let effects=m.handle(e)
        for action in effects{if case .join(let id,_,_,_)=action{last=id}}
        events+="|"+phase(m.phase)+effects.map(effect).joined(separator:";")
    }
    let result=m.result.map{$0.path+":"+bits($0.seconds)} ?? "-"
    let end=[result,m.files.joined(separator:","),bits(m.completed),bits(m.total),m.isOriginalTake ? "y":"n",m.isTrimming ? "y":"n"]
    return (events+"|"+end.joined(separator:"|")).replacingOccurrences(of:"\r\n",with:"~")
}
if CommandLine.arguments.count==1 {
    for i in 0..<200000 {print(answer(i))}
} else {
    let count=Int(CommandLine.arguments[1])!
    var sum=0
    let start=DispatchTime.now().uptimeNanoseconds
    for _ in 0..<(262144/count){
        var m=M(path:"a")
        for e in [M.Event.start,.ready,.prepared]{sum+=m.handle(e).count}
        for j in 0..<count{sum+=m.handle(.elapsed(Double(j%60))).count}
        sum+=m.handle(.stop).count+m.handle(.ended(seconds:2)).count
    }
    print(sum,Double(DispatchTime.now().uptimeNanoseconds-start)/Double(262144/count))
}
'''
with TemporaryDirectory() as tmp:
    source = Path(tmp) / "VideoMessageMachine.swift"
    source.write_text(check_output(["git", "show", f"{reference_revision}:{reference_path}"], cwd=here.parents[1], text=True))
    main = Path(tmp) / "main.swift"
    main.write_text(swift)
    exe = Path(tmp) / "reference"
    check_call(["swiftc", "-O", source, main, "-o", exe])
    reference = check_output([exe]).splitlines()
    actual = check_output(["cargo", "run", "--release", "--example", "compare"], cwd=here).splitlines()
    if len(reference) != 200000 or len(actual) != 200000:
        raise SystemExit(f"expected 200000 replies each, got Swift {len(reference)} and Rust {len(actual)}")
    errors = [i for i in range(len(actual)) if reference[i] != actual[i]]
    print(len(actual), "cases,", len(errors), "differences")
    if errors:
        i = errors[0]
        raise SystemExit((i, reference[i], actual[i]))
