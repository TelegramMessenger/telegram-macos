import ChatModeTypes
import Foundation
import LocalAgent

enum AIAssistantConfirmWidget {
    static let prefix = "confirm:"

    enum State: String {
        case pending
        case approved
        case declined
        case expired
    }

    static func data(_ confirmation: LocalAgentConfirmation, state: State, expires: Int32? = nil, always stored: LocalAgentAlwaysStored? = nil) -> String {
        let always = stored ?? LocalAgentAlwaysStored.of(confirmation)
        return AIAssistantWidgetData.fit(trimming: confirmation.text) { text in
            var object: [String: Any] = ["title": String(confirmation.title.prefix(80)), "text": text, "action": String(confirmation.actionTitle.prefix(24)), "state": state.rawValue]
            if state == .pending, let expires {
                object["expires"] = Int(expires)
            }
            if state == .pending, let label = always?.offer?.label {
                object["always"] = label
            }
            if state == .pending, let once = always?.once {
                object["once"] = once.text
            }
            if state == .pending, let reset = always?.reset {
                object["reset"] = reset.text
            }
            return object
        }
    }

    static let alwaysRequest = prefix + "always"

    static func isAlways(_ data: String) -> Bool {
        return data == alwaysRequest
    }

    static let dictatorRequest = prefix + "dictator"

    static var dictatorButton: ChatAssistantCard.Button {
        return .init(L.aiAssistant.setupStageOpenDictator, request: dictatorRequest)
    }

    static func card(for draft: AIAssistantRecord.Draft, sending: Bool, always: LocalAgentAlwaysStored? = nil) -> ChatAssistantCard {
        let status: String
        var buttons: [ChatAssistantCard.Button] = []
        switch draft.state {
        case .pending where sending:
            status = L.aiAssistant.chatContentsSending
        case .pending:
            status = L.aiAssistant.builtInCardConfirmWaiting
            buttons = [.init(L.alert.cancel, request: prefix + "no"), .init(draft.action, request: prefix + "yes")]
            if let label = always?.offer?.label {
                buttons.append(.init(label, request: alwaysRequest))
            }
            if always?.reset != nil {
                buttons.append(dictatorButton)
            }
        case .sent:
            status = draft.scheduled == true ? L.aiAssistant.chatContentsScheduled : L.aiAssistant.chatContentsSent
        case .declined:
            status = L.aiAssistant.chatContentsNotSent
        case .expired:
            status = L.aiAssistant.chatContentsExpired
        case .opened:
            status = L.aiAssistant.chatContentsInChat
        }
        let notes = draft.state == .pending ? [always?.once?.text, always?.reset?.text].compactMap { $0 }.joined(separator: "\n\n") : ""
        return ChatAssistantCard(.confirm, badge: "✉", title: L.aiAssistant.chatContentsToChat(draft.chat), subtitle: status, body: notes, buttons: buttons)
    }

    static func clock(_ data: [String: Any]) -> ChatAssistantCard.Clock? {
        guard data["state"] as? String == State.pending.rawValue, let expires = data["expires"] as? NSNumber else {
            return nil
        }
        return .countdown(to: expires.int32Value)
    }

    static func expired(_ data: String?) -> String? {
        guard let data, var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["state"] as? String == State.pending.rawValue else {
            return data
        }
        object["state"] = State.expired.rawValue
        object.removeValue(forKey: "expires")
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? data
    }

    static func state(_ data: String?) -> State? {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["action"] != nil else {
            return nil
        }
        return (object["state"] as? String).flatMap(State.init(rawValue:))
    }

    static func answer(_ data: String) -> Bool? {
        guard data.hasPrefix(prefix) else {
            return nil
        }
        switch data.dropFirst(prefix.count) {
        case "yes", "always":
            return true
        case "no":
            return false
        default:
            return nil
        }
    }

    static let html = #"""
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
:root { color-scheme: light dark; }
* { box-sizing: border-box; }
body { margin: 0; font: 14px/1.35 -apple-system, system-ui, sans-serif; color: var(--tg-theme-text-color); background: transparent; }
.card { padding: 14px; border-radius: 16px; background: var(--tg-theme-secondary-bg-color); }
.head { display: flex; align-items: center; gap: 10px; }
.badge { width: 30px; height: 30px; border-radius: 15px; flex: none; position: relative; background: var(--tg-theme-button-color); }
.badge svg { position: absolute; left: 7px; top: 7px; width: 16px; height: 16px; }
.badge path { fill: none; stroke: var(--tg-theme-button-text-color); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.card.declined .badge, .card.expired .badge { background: var(--tg-theme-hint-color); }
.title { font-weight: 600; font-size: 15px; }
.kicker { color: var(--tg-theme-hint-color); font-size: 12px; }
.text { margin-top: 10px; white-space: pre-wrap; }
.actions { display: flex; gap: 8px; margin-top: 12px; }
.button { flex: 1; text-align: center; padding: 8px 10px; border-radius: 10px; font-weight: 600; cursor: pointer; }
.cancel { background: var(--tg-theme-bg-color); color: var(--tg-theme-text-color); }
.ok { background: var(--tg-theme-button-color); color: var(--tg-theme-button-text-color); }
.always { flex-basis: 100%; background: var(--tg-theme-bg-color); color: var(--tg-theme-link-color); }
.actions { flex-wrap: wrap; }
.once { margin-top: 8px; color: var(--tg-theme-hint-color); font-size: 12px; }
.button.busy { opacity: .5; }
.result { display: none; margin-top: 12px; color: var(--tg-theme-hint-color); font-size: 13px; }
.card:not(.pending) .actions { display: none; }
.card:not(.pending) .result { display: block; }
</style>
</head>
<body>
<div id="card" class="card pending">
  <div class="head">
    <div id="badge" class="badge"></div>
    <div>
      <div id="title" class="title"></div>
      <div id="kicker" class="kicker">Waiting for you</div>
    </div>
  </div>
  <div id="text" class="text"></div>
  <div id="once" class="once"></div>
  <div class="actions">
    <div id="cancel" class="button cancel">Cancel</div>
    <div id="ok" class="button ok"></div>
    <div id="always" class="button always"></div>
  </div>
  <div id="result" class="result"></div>
</div>
<script>
var ASK = '<svg viewBox="0 0 16 16"><path d="M8 3.5v5.5M8 12.2v.3"/></svg>';
var CHECK = '<svg viewBox="0 0 16 16"><path d="M3.5 8.4l3 3 6-6.4"/></svg>';
var CROSS = '<svg viewBox="0 0 16 16"><path d="M4.5 4.5l7 7M11.5 4.5l-7 7"/></svg>';
var busy = false;

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function render() {
  var state = parse() || { state: 'pending', title: '', text: '', action: 'OK' };
  document.getElementById('card').className = 'card ' + state.state;
  document.getElementById('title').textContent = state.title;
  document.getElementById('text').textContent = state.text;
  document.getElementById('ok').textContent = state.action;
  var always = document.getElementById('always');
  always.textContent = state.always || '';
  always.style.display = state.always ? '' : 'none';
  var once = document.getElementById('once');
  once.textContent = state.once || '';
  once.style.display = state.once ? '' : 'none';
  var badge = document.getElementById('badge');
  var kicker = document.getElementById('kicker');
  var result = document.getElementById('result');
  if (state.state === 'approved') {
    badge.innerHTML = CHECK;
    kicker.textContent = 'Approved';
    result.textContent = 'You approved this. The agent is carrying it out.';
  } else if (state.state === 'declined') {
    badge.innerHTML = CROSS;
    kicker.textContent = 'Cancelled';
    result.textContent = 'Nothing was done.';
  } else if (state.state === 'expired') {
    badge.innerHTML = CROSS;
    kicker.textContent = 'Timed out';
    result.textContent = 'No answer in time, so nothing was done.';
  } else {
    badge.innerHTML = ASK;
    kicker.textContent = 'Waiting for you';
    busy = false;
    document.getElementById('ok').className = 'button ok';
    document.getElementById('cancel').className = 'button cancel';
    always.className = 'button always';
  }
}

function answer(value) {
  if (busy) return;
  busy = true;
  document.getElementById(value === 'yes' ? 'ok' : (value === 'always' ? 'always' : 'cancel')).className += ' busy';
  TelegramWidget.request('confirm:' + value).then(function () {}, function () { busy = false; render(); });
}

document.getElementById('ok').addEventListener('click', function () { answer('yes'); });
document.getElementById('cancel').addEventListener('click', function () { answer('no'); });
document.getElementById('always').addEventListener('click', function () { answer('always'); });
TelegramWidget.onEvent('chatDataChanged', render);
render();
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
