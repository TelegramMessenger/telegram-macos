import Localization
import Foundation
import ChatModeTypes
import LocalAgent

enum AIAssistantActivityWidget {
    static let stopRequest = "stop"
    static let retryRequest = "retry"
    static let detailsRequest = "details"

    static func title(_ data: String) -> String? {
        return AIAssistantActivityFacts.read(data)?.title
    }

    static func currentStep(_ data: String) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        let steps = object["steps"] as? [[String: Any]] ?? []
        if let step = steps.last(where: { ($0["s"] as? NSNumber)?.intValue != 1 }), let title = step["t"] as? String, !title.isEmpty {
            let emoji = (step["e"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let detail = (step["p"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (step["d"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return [emoji.map { $0 + " " + title } ?? title, detail].compactMap { $0 }.joined(separator: "  ")
        }
        if let note = object["note"] as? String, !note.isEmpty {
            return note
        }
        return nil
    }

    static func task(_ data: String) -> Int? {
        return AIAssistantActivityFacts.read(data)?.task
    }

    static let continueKey = AIAssistantActivityFacts.continueKey

    static func continueTarget(_ data: String) -> Int32? {
        return AIAssistantActivityFacts.read(data)?.continueTarget
    }

    static func stopped(start: Int32, end: Int32, continueAfter: Int32?) -> AIAssistantRecord.Widget {
        var object: [String: Any] = ["state": "stopped", "start": Int(start), "end": Int(end), "steps": [] as [Any], "total": 0]
        if let continueAfter {
            object[continueKey] = Int(continueAfter)
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{\"state\":\"stopped\"}"
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data)
    }

    static let settleSeconds: Int32 = 1

    static let keepKey = AIAssistantActivityFacts.keepKey

    static func finishedTurn(_ data: String, now: Int32) -> Bool {
        return AIAssistantActivityFacts.read(data)?.isFinishedTurn(now: now, settle: settleSeconds, goalPrefix: goalPrefix) == true
    }

    static func kept(_ data: String) -> String? {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        object[keepKey] = 1
        return (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func isRunning(_ data: String) -> Bool {
        return AIAssistantActivityFacts.read(data)?.isRunning == true
    }

    static func interrupted(_ data: String) -> String? {
        return settled(data, state: "failed")
    }

    static func settled(_ data: String, state: String) -> String? {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["state"] as? String == "running" else {
            return nil
        }
        var steps = object["steps"] as? [[String: Any]] ?? []
        let times = steps.flatMap { [$0["a"], $0["b"]].compactMap { ($0 as? NSNumber)?.intValue } } + [(object["start"] as? NSNumber)?.intValue].compactMap { $0 }
        for index in steps.indices {
            steps[index]["s"] = 1
        }
        object["steps"] = steps
        object["state"] = state
        object["end"] = times.max() ?? 0
        object.removeValue(forKey: "note")
        guard let encoded = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func activity(_ data: String, canStop: Bool, canContinue: Bool = false, details: [String: (input: String, output: String)] = [:]) -> ChatCustomActivity? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        func int(_ value: Any?) -> Int32? {
            return (value as? NSNumber).map { Int32(clamping: $0.int64Value) }
        }
        let raw = object["state"] as? String ?? "running"
        let state: ChatCustomActivity.State
        switch raw {
        case "done":
            state = .done
        case "failed":
            state = .failed
        case "stopped":
            state = .stopped
        default:
            state = .running
        }
        let steps = (object["steps"] as? [[String: Any]] ?? []).map { step in
            let item = ChatCustomActivity.Step(icon: step["e"] as? String ?? "•", title: step["t"] as? String ?? "", detail: (step["d"] as? String).flatMap { $0.isEmpty ? nil : $0 }, start: int(step["a"]) ?? 0, end: int(step["b"]), finished: int(step["s"]) == 1, progress: (step["p"] as? String).flatMap { $0.isEmpty ? nil : $0 }, fraction: (step["f"] as? NSNumber)?.doubleValue, group: (step[AIAssistantActivityRuns.groupKey] as? String).flatMap { $0.isEmpty ? nil : $0 })
            guard let io = details[item.key] else {
                return item
            }
            return item.with(input: io.input.isEmpty ? nil : io.input, output: io.output.isEmpty ? nil : io.output)
        }
        let title = (object["ti"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let headline: String
        switch state {
        case .done:
            headline = strings().aiAssistantActivityWidgetDone
        case .failed:
            headline = strings().aiAssistantActivityWidgetDidNotFinish
        case .stopped:
            headline = strings().aiAssistantActivityWidgetStopped
        case .running:
            if let step = steps.last(where: { !$0.finished }) {
                headline = step.progress.map { step.title + " · " + $0 } ?? step.title + "…"
            } else if let note = object["note"] as? String, !note.isEmpty {
                headline = note
            } else if let title {
                headline = title + "…"
            } else {
                headline = strings().aiAssistantActivityWidgetThinking
            }
        }
        let task = object["task"] != nil
        let continuable = state == .stopped && canContinue && object[continueKey] != nil
        return ChatCustomActivity(state: state, headline: headline, title: title, start: int(object["start"]) ?? 0, end: int(object["end"]), total: (object["total"] as? NSNumber)?.intValue ?? steps.count, steps: steps, canStop: state == .running && canStop, canRetry: state != .running && (task || continuable), hasDetails: task)
    }

    static let goalPrefix = strings().aiAssistantActivityWidgetGoalPrefix

    static func isGoal(_ data: String) -> Bool {
        return title(data)?.hasPrefix(goalPrefix) == true
    }

    static func isActivity(_ html: String) -> Bool {
        if let stock = AIAssistantStockWidget.kind(html) {
            return stock.isActivity
        }
        return matches(html)
    }

    static func matches(_ html: String) -> Bool {
        return !AIAssistantStatusWidget.isStatus(html) && html.contains("<div id=\"card\" class=\"card\">") && html.contains("TelegramWidget.onEvent('chatDataChanged', render)")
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
.card { padding: 4px 2px 6px; }
.card:not(.shown) { visibility: hidden; }
.head { display: flex; align-items: center; gap: 11px; }
.orb { width: 22px; height: 22px; flex: none; position: relative; }
\#(AIAssistantWidgetMotion.css)
.badge { display: none; position: absolute; left: 0; top: 0; width: 22px; height: 22px; border-radius: 11px; background: var(--tg-theme-button-color); animation: pop .35s cubic-bezier(.3, 1.6, .5, 1); }
.badge svg { position: absolute; left: 4px; top: 4px; width: 14px; height: 14px; }
.badge path { fill: none; stroke: var(--tg-theme-button-text-color); stroke-width: 2.4; stroke-linecap: round; stroke-linejoin: round; }
.card.failed .badge { background: var(--tg-theme-destructive-text-color, #e5484d); }
.card.stopped .badge { background: var(--tg-theme-hint-color); }
.badge rect { fill: var(--tg-theme-button-text-color); }
.card:not(.running) .spin { display: none; }
.card:not(.running) .badge { display: block; }
.text { flex: 1; min-width: 0; }
.headline { font-weight: 600; font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.headline.swap { animation: swap .3s ease-out; }
.sub { color: var(--tg-theme-hint-color); font-size: 12px; margin-top: 1px; font-variant-numeric: tabular-nums; }
.toggle { flex: none; display: flex; align-items: center; gap: 4px; color: var(--tg-theme-link-color, var(--tg-theme-button-color)); font-size: 12px; cursor: pointer; padding: 4px 0 4px 8px; }
.toggle svg { width: 10px; height: 10px; transition: transform .25s ease; }
.toggle path { fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
.card.open .toggle svg { transform: rotate(180deg); }
.card.empty .toggle { display: none; }
.details { flex: none; color: var(--tg-theme-link-color, var(--tg-theme-button-color)); font-size: 12px; cursor: pointer; padding: 4px 0 4px 10px; }
.card:not(.task) .details { display: none; }
.stop { flex: none; width: 26px; height: 26px; border-radius: 13px; margin-left: 4px; display: flex; align-items: center; justify-content: center; cursor: pointer; background: var(--tg-theme-secondary-bg-color); transition: transform .15s ease, opacity .2s ease; }
.stop:active { transform: scale(.88); }
.stop span { display: inline-block; width: 9px; height: 9px; border-radius: 2px; background: var(--tg-theme-text-color); }
.stop.busy { opacity: .45; }
.card:not(.running) .stop { display: none; }
.retry { flex: none; width: 26px; height: 26px; border-radius: 13px; margin-left: 4px; display: flex; align-items: center; justify-content: center; cursor: pointer; background: var(--tg-theme-secondary-bg-color); transition: transform .15s ease, opacity .2s ease; }
.retry:active { transform: scale(.88); }
.retry svg { width: 13px; height: 13px; fill: none; stroke: var(--tg-theme-text-color); stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.retry.busy { opacity: .45; }
.card.running .retry, .card:not(.task) .retry { display: none; }
.bar { margin-top: 11px; }
.card:not(.running) .bar { display: none; }
#steps { display: none; margin-top: 8px; }
.card.open #steps { display: block; animation: enter .3s ease-out; }
.more { color: var(--tg-theme-hint-color); font-size: 12px; padding: 2px 0 2px 34px; }
.step { display: flex; align-items: center; gap: 10px; padding: 5px 0; }
.step.fresh { animation: enter .35s ease-out; }
.icon { width: 24px; height: 24px; border-radius: 8px; flex: none; display: flex; align-items: center; justify-content: center; font-size: 13px; background: var(--tg-theme-secondary-bg-color); }
.step.running .icon { animation: breathe 1.6s ease-in-out infinite; }
.body { flex: 1; min-width: 0; }
.title { font-weight: 500; font-size: 13px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.detail { color: var(--tg-theme-hint-color); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.side { flex: none; display: flex; align-items: center; gap: 6px; color: var(--tg-theme-hint-color); font-size: 12px; font-variant-numeric: tabular-nums; }
.dot { display: inline-block; width: 12px; height: 12px; border-radius: 6px; border: 1.6px solid var(--tg-theme-hint-color); border-top-color: transparent; }
.check { width: 12px; height: 12px; animation: pop .3s ease-out; }
.check path { fill: none; stroke: var(--tg-theme-button-color); stroke-width: 2.2; stroke-linecap: round; stroke-linejoin: round; }
@keyframes spin { to { transform: rotate(360deg); } }
@keyframes breathe { 0%, 100% { opacity: 1; transform: scale(1); } 50% { opacity: .55; transform: scale(.82); } }
@keyframes enter { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
@keyframes swap { from { opacity: 0; transform: translateY(5px); } to { opacity: 1; transform: none; } }
@keyframes pop { 0% { transform: scale(.4); opacity: 0; } 100% { transform: scale(1); opacity: 1; } }
</style>
</head>
<body>
<div id="card" class="card">
  <div id="head" class="head">
    <div class="orb">\#(AIAssistantWidgetMotion.spinner)<div id="badge" class="badge"></div></div>
    <div class="text">
      <div id="headline" class="headline">Thinking…</div>
      <div id="sub" class="sub"></div>
    </div>
    <div id="toggle" class="toggle"><span id="toggleText">Steps</span><svg viewBox="0 0 10 10"><path d="M2.5 3.8l2.5 2.5 2.5-2.5"/></svg></div>
    <div id="details" class="details">Details</div>
    <div id="stop" class="stop" title="Stop"><span></span></div>
    <div id="retry" class="retry" title="Retry"><svg viewBox="0 0 12 12"><path d="M9.6 6.2A3.6 3.6 0 1 1 8.4 3.3"/><path d="M9.4 1.6v2.2H7.2"/></svg></div>
  </div>
  \#(AIAssistantWidgetMotion.track)
  <div id="steps"><div id="more" class="more" style="display: none"></div><div id="list"></div></div>
</div>
<script>
\#(AIAssistantWidgetMotion.script)
if (typeof TelegramWidget.setResizeAnchor === 'function') { TelegramWidget.setResizeAnchor('bottom'); }
var state = null;
var rows = {};
var open = false;
var rendered = false;
var lastHeadline = '';
var CHECK = '<svg viewBox="0 0 14 14"><path d="M3 7.4l2.6 2.6L11 4.4"/></svg>';
var CROSS = '<svg viewBox="0 0 14 14"><path d="M4 4l6 6M10 4l-6 6"/></svg>';
var HALT = '<svg viewBox="0 0 14 14"><rect x="4" y="4" width="6" height="6" rx="1.2"/></svg>';

function now() { return Math.floor(Date.now() / 1000); }

function fmt(seconds) {
  seconds = Math.max(0, seconds);
  if (seconds < 60) return seconds + 's';
  var m = Math.floor(seconds / 60), s = seconds % 60;
  return m + ':' + (s < 10 ? '0' : '') + s;
}

function plural(n) { return n + (n === 1 ? ' step' : ' steps'); }

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function row(step) {
  var key = step.a + '|' + step.t;
  var item = rows[key];
  if (!item) {
    var el = document.createElement('div');
    el.className = 'step';
    el.innerHTML = '<div class="icon"></div><div class="body"><div class="title"></div><div class="detail"></div></div><div class="side"><span class="time"></span><span class="mark"></span></div>';
    if (rendered && open) {
      el.classList.add('fresh');
      el.addEventListener('animationend', function () { el.classList.remove('fresh'); });
    }
    item = { el: el, icon: el.querySelector('.icon'), title: el.querySelector('.title'), detail: el.querySelector('.detail'), time: el.querySelector('.time'), mark: el.querySelector('.mark'), finished: null };
    item.icon.textContent = step.e || '•';
    item.title.textContent = step.t;
    rows[key] = item;
  }
  item.detail.textContent = step.d || '';
  item.detail.style.display = step.d ? '' : 'none';
  var finished = step.s === 1;
  if (item.finished !== finished) {
    item.finished = finished;
    item.el.classList.remove('done', 'running');
    item.el.classList.add(finished ? 'done' : 'running');
    item.mark.innerHTML = finished ? '<svg class="check" viewBox="0 0 12 12"><path d="M2.5 6.3l2.2 2.2L9.5 3.7"/></svg>' : '<span class="dot"></span>';
  }
  item.step = step;
  return { key: key, item: item };
}

function headlineText() {
  if (state.state === 'done') return 'Done';
  if (state.state === 'failed') return 'Didn\u2019t finish';
  if (state.state === 'stopped') return 'Stopped';
  var steps = state.steps || [];
  for (var i = steps.length - 1; i >= 0; i--) {
    if (steps[i].s !== 1) return steps[i].t + '…';
  }
  return state.note ? state.note : (state.ti ? 'Working…' : 'Thinking…');
}

function tick() {
  if (!state) return;
  var end = state.end || now();
  var total = state.total || 0;
  var elapsed = fmt(end - (state.start || end));
  var sub = document.getElementById('sub');
  var prefix = state.ti ? state.ti + ' · ' : '';
  if (state.state === 'running') {
    sub.textContent = prefix + elapsed + (total ? ' · ' + plural(total) : '');
  } else {
    sub.textContent = prefix + (state.state === 'done' ? 'Took ' : 'After ') + elapsed + (total ? ' · ' + plural(total) : '');
  }
  for (var key in rows) {
    var item = rows[key];
    if (!item.step) continue;
    var stepEnd = item.step.b || (state.state === 'running' ? now() : end);
    var took = stepEnd - item.step.a;
    item.time.textContent = item.finished && took < 1 ? '' : fmt(took);
  }
}

function render() {
  var next = parse();
  if (!next) return;
  state = next;
  var total = state.total || 0;
  document.getElementById('card').className = 'card shown ' + state.state + (open ? ' open' : '') + (total ? '' : ' empty') + (state.task ? ' task' : '');
  document.getElementById('badge').innerHTML = state.state === 'failed' ? CROSS : (state.state === 'stopped' ? HALT : CHECK);
  var text = headlineText();
  var headline = document.getElementById('headline');
  if (text !== lastHeadline) {
    headline.textContent = text;
    if (rendered) {
      headline.classList.remove('swap');
      void headline.offsetWidth;
      headline.classList.add('swap');
    }
    lastHeadline = text;
  }
  document.getElementById('toggleText').textContent = open ? 'Hide' : 'Steps';
  var hidden = total - (state.steps || []).length;
  var more = document.getElementById('more');
  more.style.display = hidden > 0 ? '' : 'none';
  more.textContent = '+' + hidden + (hidden === 1 ? ' earlier step' : ' earlier steps');
  var list = document.getElementById('list');
  var keep = {};
  (state.steps || []).forEach(function (step) {
    var r = row(step);
    keep[r.key] = true;
    if (r.item.el.parentNode !== list) list.appendChild(r.item.el);
  });
  for (var key in rows) {
    if (!keep[key]) {
      if (rows[key].el.parentNode) rows[key].el.parentNode.removeChild(rows[key].el);
      delete rows[key];
    }
  }
  tick();
  motion(state.state === 'running');
  rendered = true;
}

render();
TelegramWidget.onEvent('chatDataChanged', render);
document.getElementById('toggle').addEventListener('click', function () {
  open = !open;
  render();
});
document.getElementById('details').addEventListener('click', function () {
  TelegramWidget.request('details').then(function () {}, function () {});
});
document.getElementById('stop').addEventListener('click', function () {
  var button = document.getElementById('stop');
  if (button.classList.contains('busy')) return;
  button.classList.add('busy');
  TelegramWidget.request('stop').then(function () {}, function () { button.classList.remove('busy'); });
});
document.getElementById('retry').addEventListener('click', function () {
  var button = document.getElementById('retry');
  if (button.classList.contains('busy')) return;
  button.classList.add('busy');
  TelegramWidget.request('retry').then(function () {}, function () { button.classList.remove('busy'); });
});
setInterval(function () { if (state && state.state === 'running') tick(); }, 1000);
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
