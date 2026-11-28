import Localization
import Foundation
import LocalAgent

enum AIAssistantStatusWidget {
    enum State: String {
        case offline
        case opening
        case retrying
        case queued
        case checking
        case replaying
        case answered
        case superseded

        var card: AIAssistantStatusCard {
            switch self {
            case .offline, .opening, .retrying:
                return .offline
            case .queued, .checking, .replaying:
                return .queued
            case .answered, .superseded:
                return .settled
            }
        }
    }

    struct Card {
        let state: State
        let after: Int32?
        var detail: String? = nil
    }

    static func isStatus(_ html: String) -> Bool {
        return html == self.html
    }

    static func isQueuedReply(_ text: String) -> Bool {
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(LocalAgentClient.queuedReplyPrefix)
    }

    static func queuedDetail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(LocalAgentClient.queuedReplyPrefix) else {
            return nil
        }
        let rest = trimmed.dropFirst(LocalAgentClient.queuedReplyPrefix.count)
        guard rest.hasPrefix(":") else {
            return nil
        }
        let detail = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? nil : detail
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isStatus(widget.html), let data = widget.data?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let state = (object["state"] as? String).flatMap(State.init) else {
            return nil
        }
        return Card(state: state, after: (object["after"] as? NSNumber).map { $0.int32Value }, detail: object["detail"] as? String)
    }

    static func widget(_ state: State, after: Int32?, detail: String? = nil) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data(state, after: after, detail: detail))
    }

    static func data(_ state: State, after: Int32?, detail: String? = nil) -> String {
        let text = self.text(state)
        var object: [String: Any] = ["state": state.rawValue, "title": text.title, "text": text.text, "kicker": text.kicker]
        if let detail, state.card == .queued {
            object["detail"] = detail
            if state == .queued {
                object["title"] = strings().aiAssistantStatusWidgetWaitingForModel
                object["text"] = detail
            }
        }
        if let after {
            object["after"] = Int(after)
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func text(_ state: State) -> (title: String, kicker: String, text: String) {
        switch state {
        case .offline:
            return (strings().aiAssistantStatusWidgetDictatorNotRunning, strings().aiAssistantStatusWidgetNotSent, strings().aiAssistantStatusWidgetOpenDictatorInfo)
        case .opening:
            return (strings().aiAssistantStatusWidgetOpeningDictator, strings().aiAssistantStatusWidgetWaitingToConnect, strings().aiAssistantStatusWidgetWaitingToConnectInfo)
        case .retrying:
            return (strings().aiAssistantStatusWidgetSendingAgain, strings().aiAssistantStatusWidgetConnecting, strings().aiAssistantStatusWidgetTryingAgainInfo)
        case .queued:
            return (strings().aiAssistantStatusWidgetAgentAway, strings().aiAssistantStatusWidgetMessageSaved, strings().aiAssistantStatusWidgetMessageSavedInfo)
        case .checking:
            return (strings().aiAssistantStatusWidgetCheckingAgent, strings().aiAssistantStatusWidgetMessageSaved, strings().aiAssistantStatusWidgetCheckingAgentInfo)
        case .replaying:
            return (strings().aiAssistantStatusWidgetAgentBack, strings().aiAssistantStatusWidgetAnsweringNow, strings().aiAssistantStatusWidgetAnsweringInfo)
        case .answered:
            return (strings().aiAssistantStatusWidgetAgentBack, strings().aiAssistantStatusWidgetAnswered, strings().aiAssistantStatusWidgetAnsweredInfo)
        case .superseded:
            return (strings().aiAssistantStatusWidgetDictatorWasNotRunning, strings().aiAssistantStatusWidgetNotSent, strings().aiAssistantStatusWidgetMessageNotSentInfo)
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
.badge { width: 34px; height: 34px; border-radius: 17px; flex: none; position: relative; background: var(--tg-theme-button-color); }
.badge svg { position: absolute; left: 8px; top: 8px; width: 18px; height: 18px; }
.badge path, .badge circle { fill: none; stroke: var(--tg-theme-button-text-color); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.card.offline .badge, .card.superseded .badge { background-color: var(--tg-theme-destructive-text-color); }
.card.answered .badge { background: var(--tg-theme-hint-color); }
.title { font-weight: 600; font-size: 15px; }
.kicker { color: var(--tg-theme-hint-color); font-size: 12px; }
.text { margin-top: 10px; color: var(--tg-theme-text-color); }
.card.answered .text, .card.superseded .text { color: var(--tg-theme-hint-color); }
.dots { display: inline-block; width: 18px; text-align: left; }
.dots i { display: inline-block; width: 4px; height: 4px; margin-right: 2px; border-radius: 2px; background: var(--tg-theme-hint-color); opacity: .3; animation: pulse 1.2s infinite; }
.dots i:nth-child(2) { animation-delay: .2s; }
.dots i:nth-child(3) { animation-delay: .4s; }
.card:not(.busy) .dots { display: none; }
@keyframes pulse { 0%, 100% { opacity: .25; } 50% { opacity: 1; } }
</style>
</head>
<body>
<div id="card" class="card">
  <div class="head">
    <div id="badge" class="badge"></div>
    <div>
      <div id="title" class="title"></div>
      <div class="kicker"><span id="kicker"></span> <span class="dots"><i></i><i></i><i></i></span></div>
    </div>
  </div>
  <div id="text" class="text"></div>
</div>
<script>
var PLUG = '<svg viewBox="0 0 18 18"><path d="M6 2.5v3.5M12 2.5v3.5M4.5 6h9v2.5a4.5 4.5 0 0 1-9 0zM9 13v3"/></svg>';
var HOURGLASS = '<svg viewBox="0 0 18 18"><path d="M5 2.5h8M5 15.5h8M5.5 2.5c0 3.5 7 3.5 7 6.5s-7 3-7 6.5M12.5 2.5c0 3.5-7 3.5-7 6.5s7 3 7 6.5"/></svg>';
var CHECK = '<svg viewBox="0 0 18 18"><path d="M4 9.4l3.2 3.2 6.8-7.2"/></svg>';
var CROSS = '<svg viewBox="0 0 18 18"><path d="M5 5l8 8M13 5l-8 8"/></svg>';
var BUSY = { opening: 1, retrying: 1, checking: 1, replaying: 1 };

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function render() {
  var state = parse() || { state: 'queued', title: '', text: '', kicker: '' };
  document.getElementById('card').className = 'card ' + state.state + (BUSY[state.state] ? ' busy' : '');
  document.getElementById('title').textContent = state.title;
  document.getElementById('kicker').textContent = state.kicker;
  document.getElementById('text').textContent = state.text;
  var badge = document.getElementById('badge');
  if (state.state === 'answered') {
    badge.innerHTML = CHECK;
  } else if (state.state === 'superseded') {
    badge.innerHTML = CROSS;
  } else if (state.state === 'offline' || state.state === 'opening' || state.state === 'retrying') {
    badge.innerHTML = PLUG;
  } else {
    badge.innerHTML = HOURGLASS;
  }
}

TelegramWidget.onEvent('chatDataChanged', render);
render();
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
