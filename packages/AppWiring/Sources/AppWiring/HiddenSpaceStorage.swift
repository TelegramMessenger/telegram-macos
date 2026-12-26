import Foundation
import HiddenChats
import HiddenSpace
import TelegramCore

func updateHiddenSpacePhrase(account: Account, phrase: String, repeated: String, change: Bool?, reply: @escaping (String) -> Void) {
    guard let normalized = HiddenSpacePhrase.normalize(phrase) else { return reply("phrase") }
    guard HiddenSpacePhrase.normalize(repeated) == normalized else { return reply("repeat") }
    let entry = HiddenChatsEntry.shared
    guard let store = entry.spaceStore else { return reply("unavailable") }
    guard let change else { return reply("ok") }
    let hidden = HiddenChatsContext.context(for: account)
    DispatchQueue.global(qos: .userInitiated).async {
        let result: String
        do {
            if change {
                try hidden.changePhrase(to: normalized, store: store)
            } else {
                let creation = try store.create(phrase: normalized, avoiding: entry.occupiedSlots)
                entry.setSlot(creation.slot.index, occupied: true)
            }
            result = "ok"
        } catch HiddenSpaceError.phraseInUse where change {
            result = "inUse"
        } catch {
            result = "failed"
        }
        DispatchQueue.main.async { reply(result) }
    }
}
