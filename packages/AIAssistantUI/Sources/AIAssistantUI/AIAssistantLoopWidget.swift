import Foundation
import LocalAgent

enum AIAssistantLoopWidget {
    struct Card {
        let id: Int
        let ended: Bool
        let object: [String: Any]
    }

    static func isLoop(_ html: String) -> Bool {
        return html == self.html
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isLoop(widget.html), let data = widget.data?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
            return nil
        }
        return Card(id: id, ended: object["ended"] as? Bool == true, object: object)
    }

    static func widget(_ loop: LocalAgentLoop) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: encode(loop.cardData))
    }

    static func encode(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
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
.loop { padding: 12px 14px; border-radius: 16px; background: var(--tg-theme-secondary-bg-color); }
.head { display: flex; align-items: center; gap: 10px; }
.badge { width: 30px; height: 30px; border-radius: 15px; flex: none; text-align: center; line-height: 30px; font-size: 15px; background: var(--tg-theme-button-color); color: var(--tg-theme-button-text-color); }
.loop.ended .badge { background: var(--tg-theme-hint-color); }
.title { font-weight: 600; font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.kicker { color: var(--tg-theme-hint-color); font-size: 12px; }
.status { margin-top: 8px; font-size: 13px; font-variant-numeric: tabular-nums; }
.loop.running .status { color: var(--tg-theme-link-color, var(--tg-theme-button-color)); }
.loop.ended .status { color: var(--tg-theme-hint-color); }
.reason { margin-top: 3px; color: var(--tg-theme-hint-color); font-size: 12px; }
</style>
</head>
<body>
<div id="loop" class="loop">
  <div class="head">
    <div class="badge">&#x1F501;</div>
    <div style="min-width: 0; flex: 1;">
      <div id="title" class="title"></div>
      <div id="kicker" class="kicker"></div>
    </div>
  </div>
  <div id="status" class="status"></div>
  <div id="reason" class="reason"></div>
</div>
<script>
var state = null;

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function clock(seconds) {
  if (seconds >= 3600) {
    var hours = Math.floor(seconds / 3600);
    var minutes = Math.floor((seconds % 3600) / 60);
    return hours + ' h ' + (minutes < 10 ? '0' : '') + minutes + ' min';
  }
  var m = Math.floor(seconds / 60);
  var s = seconds % 60;
  return m + ':' + (s < 10 ? '0' : '') + s;
}

function line() {
  if (!state) {
    return '';
  }
  if (state.ended) {
    return 'Stopped after ' + state.runs + (state.runs === 1 ? ' run' : ' runs');
  }
  var parts = [];
  if (state.running) {
    parts.push('Running now…');
  } else {
    var left = Math.max(0, Math.round(state.next - Date.now() / 1000));
    parts.push(left > 0 ? 'Next in ' + clock(left) : 'Next run any moment');
  }
  parts.push('ran ' + state.runs + '×');
  if (state.quiet > 0) {
    parts.push(state.quiet + '× nothing new');
  }
  return parts.join(' · ');
}

function tick() {
  document.getElementById('status').textContent = line();
}

function render() {
  state = parse();
  if (!state) {
    return;
  }
  document.getElementById('loop').className = 'loop' + (state.ended ? ' ended' : state.running ? ' running' : '');
  document.getElementById('title').textContent = state.title || '';
  document.getElementById('kicker').textContent = 'Loop #' + state.id + (state.pace ? ' · ' + state.pace : '');
  document.getElementById('reason').textContent = !state.ended && state.reason ? state.reason : '';
  tick();
}

TelegramWidget.onEvent('chatDataChanged', render);
render();
setInterval(tick, 1000);
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
