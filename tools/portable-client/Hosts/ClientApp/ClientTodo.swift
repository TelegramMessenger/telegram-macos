import LoomCore
import Postbox
import TelegramCore

struct ClientTodo {
    struct Item: Equatable {
        let task: TelegramMediaTodo.Item
        let checkedBy: PeerId?

        var checked: Bool { checkedBy != nil }
    }

    struct Pending {
        private var items: [MessageId: Set<Int32>] = [:]
        private var reloading = Set<MessageId>()

        mutating func begin(_ id: MessageId, item: Int32) -> Bool {
            !reloading.contains(id) && items[id, default: []].insert(item).inserted
        }

        mutating func finish(_ id: MessageId, item: Int32, failed: Bool) -> Bool {
            guard items[id]?.remove(item) != nil else { return false }
            if failed { reloading.insert(id) }
            guard items[id]?.isEmpty == true else { return false }
            items[id] = nil
            return reloading.contains(id)
        }

        mutating func reloaded(_ id: MessageId) { reloading.remove(id) }
    }

    enum Change: Equatable {
        case stale, forwarded, restricted, premium
        case update(completed: [Int32], incompleted: [Int32])
    }

    let list: TelegramMediaTodo
    let items: [Item]

    init?(_ message: Message) {
        guard let list = message.media.first as? TelegramMediaTodo, message.media.count == 1, message.adAttribute == nil,
              !message.containsSecretMedia, !list.text.isEmpty, !list.items.isEmpty,
              list.items.allSatisfy({ !$0.text.isEmpty }), Set(list.items.map(\.id)).count == list.items.count else { return nil }
        self.list = list
        let checks = Dictionary(list.completions.map { ($0.id, $0.completedBy) }, uniquingKeysWith: { first, _ in first })
        items = list.items.map { Item(task: $0, checkedBy: checks[$0.id]) }
    }

    static func change(_ item: Item, in message: Message, account: PeerId, premium: Bool) -> Change {
        guard message.id.namespace == Namespaces.Message.Cloud, let current = ClientTodo(message), current.items.contains(item) else { return .stale }
        if message.forwardInfo != nil { return .forwarded }
        guard current.list.flags.contains(.othersCanComplete) || message.author?.id == account else { return .restricted }
        guard premium else { return .premium }
        return item.checked ? .update(completed: [], incompleted: [item.task.id]) : .update(completed: [item.task.id], incompleted: [])
    }

    private func title(_ labels: ClientLabels) -> String {
        labels.text(list.flags.contains(.othersCanComplete) ? "Chat.Message.Todo.Title.Group" : "Chat.Message.Todo.Title.Single")
    }

    private func total(_ labels: ClientLabels) -> String {
        labels.text("Chat.Message.Todo.Total", String(items.filter(\.checked).count), String(items.count))
    }

    func paragraphs(_ labels: ClientLabels, message: Message, side: String) -> [ClientParagraph] {
        let gray = "palette.grayTextBubble_" + side
        func caption(_ text: String) -> ClientRun { ClientRun(text: text, size: 12, color: gray) }
        func runs(_ text: String, _ entities: [MessageTextEntity]) -> [ClientRun] {
            let styles = entities.filter {
                switch $0.type {
                case .Bold, .Italic, .Underline, .Strikethrough, .Spoiler: return true
                default: return false
                }
            }
            return ClientParagraph.read(text, styles, side: side).flatMap(\.runs)
        }
        var heading = runs(list.text, list.textEntities)
        for i in heading.indices { heading[i].weight = "semibold" }
        var parts = [ClientParagraph(runs: heading), ClientParagraph(runs: [caption(title(labels))])]
        for item in items {
            var name = runs(item.task.text, item.task.entities)
            if item.checked {
                for i in name.indices { name[i].strike = true }
                if list.flags.contains(.othersCanComplete), let id = item.checkedBy, let peer = message.peers[id] {
                    name.append(caption("\n" + labels.person(peer)))
                }
            }
            parts.append(ClientParagraph(runs: name))
        }
        parts.append(ClientParagraph(runs: [caption(total(labels))]))
        return parts
    }

    func accessibility(_ labels: ClientLabels) -> Value {
        func spoken(_ text: String, _ entities: [MessageTextEntity]) -> String {
            for entity in entities {
                if case .Spoiler = entity.type { return labels.text("TextView.Transform.Spoiler") }
            }
            return text
        }
        let names = items.map { spoken($0.task.text, $0.task.entities) }
        let value = zip(items, names).map { labels.text($0.checked ? "VoiceOver.Common.Checked" : "VoiceOver.Common.Unchecked") + " " + $1 }
        let actions = zip(items, names).map { Value.string(labels.text($0.checked ? "Chat.Context.Todo.Uncheck" : "Chat.Context.Todo.Check") + " " + $1) }
        return ["al": .string(title(labels) + " " + spoken(list.text, list.textEntities)), "av": .string(([total(labels)] + value).joined(separator: ", ")),
                "aa": .list(actions), "ah": "", "dx": 0, "dd": 0]
    }
}
