import AppKit
import ColorPalette
import SwiftSignalKit
import TGUIKit

_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
let assets = imagePaths.map { name, path -> NSImage in
  let image = NSImage(contentsOfFile: path)!
  image.setName(name)
  return image
}
let initial = PresentationTheme.current
let appearance = TelegramPresentationTheme(
  colors: nightAccentPalette,
  search: SearchTheme(
    nightAccentPalette.grayBackground,
    NSImage(named: "Icon_SearchField")!.precomposed(nightAccentPalette.grayText),
    NSImage(named: "Icon_SearchClear")!.precomposed(nightAccentPalette.grayText), { "Search" },
    nightAccentPalette.text, nightAccentPalette.grayText), inputTheme: initial.inputTheme)
theme = appearance
updateTheme(appearance)
System.liquidGlass = true
let window = Window(
  contentRect: NSMakeRect(130, 130, 1000, 550), styleMask: [.titled, .resizable, .closable],
  backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.title = "PR40 search integration — generic data"
let root = View(frame: NSMakeRect(0, 0, 1000, 550))
root.backgroundColor = theme.colors.background
window.contentView = root
let context = FixtureContext(window)
let interaction = ChatInteraction(
  chatLocation: .peer(.init(value: 1)), context: context, mode: .history)
interaction.presentation.peer = Peer(1, "Project Updates", group: true)
var requests: [(String, PeerId?)] = []
var jumps: [MessageId] = []
var cancellations = 0
let lateResults = ValuePipe<([Message], SearchMessagesState?, Int32)>()
let status = NSTextField(
  labelWithString: "Native search controls · controlled test data · no Telegram account")
status.textColor = theme.colors.grayText
status.frame = NSMakeRect(20, 480, 950, 24)
root.addSubview(status)
var closeSearch: () -> Void = {}
let operations = ChatSearchInteractions(
  searchRequest: { query, peer, _, _ in
    requests.append((query, peer))
    if query == "late" { return lateResults.signal() }
    status.stringValue = "Request: \(query) · sender \(peer?.value.description ?? "any")"
    return .single(
      (
        [
          Message(id: .init(value: 1), text: "\(query) — first result"),
          Message(id: .init(value: 2), text: "\(query) — second result"),
          Message(id: .init(value: 3), text: "\(query) — third result"),
        ], .init(offset: 0), 3
      ))
  },
  jump: { message in
    jumps.append(message.id)
    status.stringValue = "Jumped to result #\(message.id.value)"
  }, cancel: { closeSearch() }, calendarAction: { _ in })
let state = ChatHeaderState(main: .search(operations, nil, nil, nil, nil, interaction.chatLocation))
let host = View()
root.addSubview(host)
let search = ChatSearchHeader(interaction, state: state, frame: NSMakeRect(0, 0, 600, 40))
host.addSubview(search)
closeSearch = {
  search.remove(animated: false)
  host.removeFromSuperview()
  window.makeFirstResponder(nil)
  cancellations += 1
  status.stringValue = "Search closed"
}
interaction.clearSearch = closeSearch
func drain(_ seconds: Double = 0.1) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
var checks = 0
var failures: [String] = []
func check(_ v: @autoclosure () -> Bool, _ message: String) {
  if !v() {
    failures.append(message)
    print("FAIL: \(message)")
    fflush(stdout)
  }
  checks += 1
}
search.setFrameSize(NSMakeSize(600, 40))
search.updateLayout(size: search.frame.size, transition: .immediate)
search.applySearchResponder(false)
search.testSearchView.input.selectAll(nil)
search.testSearchView.input.insertText("late", replacementRange: NSRange(location: NSNotFound, length: 0))
drain(0.5)
check(requests.last?.0 == "late", "Search request was not in flight before closing")
let jumpsBeforeClose = jumps.count
search.testButtons[4].send(event: .Click)
lateResults.putNext(([Message(id: .init(value: 99), text: "Late result")], .init(offset: 0), 1))
drain(0.5)
check(jumps.count == jumpsBeforeClose, "A late result scrolled the chat after search closed")
window.orderOut(nil)
guard failures.isEmpty else { exit(1) }
print("Late search result was ignored after Cancel")
