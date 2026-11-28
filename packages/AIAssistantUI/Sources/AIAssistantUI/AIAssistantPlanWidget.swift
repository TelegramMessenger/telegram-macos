import Localization
import Foundation
import LocalAgent

enum AIAssistantPlanWidget {
    enum State: String {
        case ready
        case approved
    }

    struct Card {
        let plan: AIAssistantPlan
        let state: State
    }

    static func isPlan(_ html: String) -> Bool {
        return html == self.html
    }

    static func widget(_ plan: AIAssistantPlan, state: State) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data(plan, state: state))
    }

    static func data(_ plan: AIAssistantPlan, state: State) -> String {
        let steps = strings().aiAssistantPlanWidgetStepsOther(plan.steps.count)
        let kicker: String
        switch state {
        case .ready:
            kicker = steps + strings().aiAssistantPlanWidgetNothingChangesUntilYouRunIt
        case .approved:
            kicker = steps + strings().aiAssistantPlanWidgetApproved
        }
        let object: [String: Any] = ["v": 1, "state": state.rawValue, "title": plan.title, "steps": plan.steps, "note": plan.note, "kicker": kicker]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isPlan(widget.html), let data = widget.data?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let state = (object["state"] as? String).flatMap(State.init), let steps = object["steps"] as? [String], !steps.isEmpty else {
            return nil
        }
        return Card(plan: AIAssistantPlan(title: object["title"] as? String ?? AIAssistantPlan.defaultTitle, steps: steps, note: object["note"] as? String ?? ""), state: state)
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
.plan { padding: 14px; border-radius: 16px; background: var(--tg-theme-secondary-bg-color); }
.head { display: flex; align-items: center; gap: 10px; }
.badge { width: 34px; height: 34px; border-radius: 17px; flex: none; position: relative; background: var(--tg-theme-button-color); }
.badge svg { position: absolute; left: 8px; top: 8px; width: 18px; height: 18px; }
.badge path { fill: none; stroke: var(--tg-theme-button-text-color); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.plan.approved .badge { background: var(--tg-theme-hint-color); }
.title { font-weight: 600; font-size: 15px; }
.kicker { color: var(--tg-theme-hint-color); font-size: 12px; }
.note { margin-top: 10px; white-space: pre-wrap; }
.steps { margin-top: 8px; }
.step { display: flex; gap: 10px; padding: 5px 0; }
.num { width: 20px; height: 20px; flex: none; border-radius: 10px; font-size: 12px; font-weight: 600; line-height: 20px; text-align: center; color: var(--tg-theme-button-text-color); background: var(--tg-theme-button-color); }
.text { flex: 1; min-width: 0; }
.plan.approved .num { background: var(--tg-theme-hint-color); }
.plan.approved .text { color: var(--tg-theme-hint-color); }
</style>
</head>
<body>
<div id="plan" class="plan">
  <div class="head">
    <div id="badge" class="badge"></div>
    <div>
      <div id="title" class="title"></div>
      <div id="kicker" class="kicker"></div>
    </div>
  </div>
  <div id="note" class="note"></div>
  <div id="steps" class="steps"></div>
</div>
<script>
var LIST = '<svg viewBox="0 0 18 18"><path d="M7 4.5h8M7 9h8M7 13.5h8M3 4.5h.5M3 9h.5M3 13.5h.5"/></svg>';
var CHECK = '<svg viewBox="0 0 18 18"><path d="M4 9.4l3.2 3.2 6.8-7.2"/></svg>';

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function render() {
  var plan = parse() || { state: 'ready', title: '', kicker: '', note: '', steps: [] };
  document.getElementById('plan').className = 'plan ' + plan.state;
  document.getElementById('title').textContent = plan.title;
  document.getElementById('kicker').textContent = plan.kicker;
  var note = document.getElementById('note');
  note.textContent = plan.note || '';
  note.style.display = plan.note ? 'block' : 'none';
  document.getElementById('badge').innerHTML = plan.state === 'approved' ? CHECK : LIST;
  var list = document.getElementById('steps');
  while (list.firstChild) {
    list.removeChild(list.firstChild);
  }
  (plan.steps || []).forEach(function (step, index) {
    var row = document.createElement('div');
    row.className = 'step';
    var num = document.createElement('div');
    num.className = 'num';
    num.textContent = String(index + 1);
    var text = document.createElement('div');
    text.className = 'text';
    text.textContent = step;
    row.appendChild(num);
    row.appendChild(text);
    list.appendChild(row);
  });
}

TelegramWidget.onEvent('chatDataChanged', render);
render();
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
