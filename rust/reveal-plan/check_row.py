from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
root = here.parents[1]
chat = root / "packages/ChatUI/Sources/ChatUI"
bridge = root / "packages/TelegramRust/Sources"
row = (chat / "ChatCompactTextItem.swift").read_text()
host = (chat / "ChatLoomRichDocumentHost.swift").read_text()
compact = (chat / "Compact/ChatLoomDrawnRichText.swift").read_text()
cost = (root / "packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageV2RevealCost.swift").read_text()


def part(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]


layout = part((here / "compare.py").read_text(), 'layout = r"""', 'enum Piece').split('"""', 1)[1]
call = "guard let bytes = telegram_reveal_plan("
assert cost.count(call) == 1
cost = cost.replace("public ", "").replace("import TelegramRust", "import CTelegramRust")
cost = cost.replace(call, "requests += 1\n        if pieces.isEmpty { sizes += 1 }\n        " + call)
opened = "telegram_text_reveal_open("
assert cost.count(opened) == 1
cost = cost.replace(opened, "recordOpen(")

source = layout + cost + """
var requests = 0
var sizes = 0
var opened = 0
func recordOpen(_ id: UInt64, _ words: [UInt64], _ length: Int) -> TelegramRustAnswer {
    opened += 1
    return telegram_text_reveal_open(id, words, length)
}
final class Atomic<T> {
    var value: T
    init(value: T) { self.value = value }
    func with<U>(_ f: (T) -> U) -> U { f(value) }
    func modify(_ f: (T) -> T) -> T { value = f(value); return value }
}
""" + part(compact, "struct RichDraftRevealProgress", "enum ChatLoomDrawnRichTextShowMore") + """
final class ChatCompactTextItem {
    let richStreaming = true
    let stableId: AnyHashable = 1
    var richDocumentLayout: InstantPageV2Layout { richLayout! }
    var measuredLayoutCache: Int?
    var measuredWidth: CGFloat = 100
    func measure(_ width: CGFloat) {}
    func noteHeightOfRow(animated: Bool) {}
    func resize(_ layout: InstantPageV2Layout) {
        richLayout = layout
        richCostMap = layout.computeRevealCostMap()
    }
""" + part(row, "    private(set) var richCostMap:", "    private var revealProgress:") + """
    private var revealProgress: RichDraftRevealProgress?
""" + part(row, "    private(set) var richLayout:", "\n") + """
    func read() -> (CGSize, CGFloat) {
        struct Body { let size: CGSize; let lastLine: Int?; let forcesLine: Bool }
        var richContent: Body
        var streamHeightDelta: CGFloat = 0
        let layout = richLayout!
""" + part(row, "            if richStreaming {\n                let ", "            } else if let more = showMoreText") + """
        } else { fatalError() }
        return (richContent.size, streamHeightDelta)
    }
}
""" + part(row, "extension ChatCompactTextItem {\n    var isStreaming:", "extension ChatCompactTextItem {\n    var richDocumentLayout:") + """
enum Key: Hashable { case main, segment(InstantPageV2RevealCostMap.DraftSegmentKey) }
struct Run { let samples: [(time: Double, count: Int)] }
func step(_ item: ChatCompactTextItem, _ runs: [Key: Run], _ pieceSpecs: [(top: Int?, kind: UInt8)]) {
    let first = runs.values.compactMap { $0.samples.first?.time }.min()!
    let costMap = item.richCostMap!
""" + part(host, "        let mainSamples =", "        schedule(item, after: answer?.delay)") + """
}
"""

checks = """
let item = ChatCompactTextItem()
let frame = CGRect(x: 0, y: 0, width: 30, height: 20)
let line = Row(frame: frame, range: NSRange(location: 0, length: 10))
let block = Block(frame: frame, textItem: InstantPageTextItem(lines: [line]))
var layout = InstantPageV2Layout(contentSize: frame.size, items: [.text(block)])
let runs = [Key.main: Run(samples: [(0, 15), (1, 30)])]
item.resize(layout)
step(item, runs, [(0, 1)])
item.resize(layout)
requests = 0
sizes = 0
opened = 0
let measured = item.read()
precondition(requests == 1 && sizes == 1 && opened == 1 && measured.0.width == 15)
step(item, runs, [(0, 1)])
precondition(requests == 2 && item.read() == measured && requests == 2 && sizes == 1 && opened == 1, "resize needs one measurement and one plan")
step(item, runs, [(0, 1)])
precondition(requests == 3 && sizes == 1 && opened == 1, "warm frame needs one plan")
item.loomFinishReveal()
let map = layout.computeRevealCostMap()
let endpoints: [(time: Double, count: Int)] = [(0, 0), (1, 30)]
let prior = opened
precondition(map.revealPlan(layout: layout, main: [(0, 0)], segments: [:], pieces: []) != nil && opened == prior)
precondition(map.revealPlan(layout: layout, main: endpoints, segments: [:], pieces: []) != nil && opened == prior + 1)
precondition(map.revealPlan(layout: layout, main: endpoints, segments: [:], pieces: []) != nil && opened == prior + 1)
func move(_ progress: RichDraftRevealProgress, width: CGFloat) {
    instantPageStreamRevealCursors.value[item.stableId] = progress
    let before = requests
    precondition(item.read().0.width == width && item.read().0.width == width)
    precondition(requests == before + 1, "measure once per resolved cursor")
}
move(.init(cursor: 15), width: 15)
move(.init(cursor: 30), width: 30)
layout.draftGroupItems = [(Group(id: "a", noAnimate: false), 0..<1)]
item.resize(layout)
let key = item.richCostMap!.draftSegments[0].key
move(.init(cursor: 30, draftCursors: [key: 15]), width: 15)
move(.init(cursor: 30, draftCursors: [key: 30]), width: 30)
print("resize 2, warm 1, main and draft cursor changes 1 each")
"""

with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    main = tmp / "main.swift"
    main.write_text(source + checks)
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", "-I", bridge / "CTelegramRust",
                    bridge / "TelegramRust/TelegramRust.swift", main, "-L", root / "rust/app/build",
                    "-lloom_bridge", "-o", tmp / "row"], check=True)
    subprocess.run([tmp / "row"], check=True)
