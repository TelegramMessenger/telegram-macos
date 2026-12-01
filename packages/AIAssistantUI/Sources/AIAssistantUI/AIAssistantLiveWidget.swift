import Foundation

enum AIAssistantLiveWidget {
    static let stopRequest = "live:stop"

    static func isLive(_ html: String) -> Bool {
        return html.contains("<div id=\"live\" class=\"live\">")
    }

    static func key(_ data: String) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
        return object?["key"] as? String
    }

    static func data(key: String, live: Bool, title: String, started: Date, speaking: String?, speakers: Int, lines: Int, error: String?) -> String {
        var object: [String: Any] = ["key": key, "state": live ? "live" : "ended", "title": title, "started": Int(started.timeIntervalSince1970), "speakers": speakers, "lines": lines]
        object["speaking"] = speaking
        object["error"] = error
        if !live {
            object["ended"] = Int(Date().timeIntervalSince1970)
        }
        let json = (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
        return json ?? "{}"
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
.live { padding: 4px 2px 6px; }
.head { display: flex; align-items: center; gap: 10px; }
.dot { width: 22px; height: 22px; flex: none; position: relative; }
.dot i { position: absolute; left: 6px; top: 6px; width: 10px; height: 10px; border-radius: 5px; background: #e5484d; }
.dot b { position: absolute; left: 1px; top: 1px; width: 20px; height: 20px; border-radius: 10px; border: 2px solid #e5484d; opacity: 0; animation: ping 1.6s ease-out infinite; }
.ended .dot i { background: var(--tg-theme-hint-color); }
.ended .dot b { display: none; }
@keyframes ping { 0% { transform: scale(.5); opacity: .7; } 100% { transform: scale(1.25); opacity: 0; } }
.headline { font-weight: 600; font-size: 15px; }
.sub { color: var(--tg-theme-hint-color); font-size: 12px; margin-top: 1px; }
.clock { margin-left: auto; color: var(--tg-theme-hint-color); font-size: 13px; font-variant-numeric: tabular-nums; }
.now { display: flex; align-items: center; gap: 8px; margin-top: 10px; min-height: 18px; font-size: 13px; }
.ended .now { display: none; }
.bars { display: flex; align-items: flex-end; gap: 2px; height: 14px; width: 16px; flex: none; }
.bars span { width: 3px; border-radius: 2px; background: var(--tg-theme-button-color); height: 4px; }
.talking .bars span { animation: eq .9s ease-in-out infinite; }
.talking .bars span:nth-child(2) { animation-delay: .15s; }
.talking .bars span:nth-child(3) { animation-delay: .3s; }
.talking .bars span:nth-child(4) { animation-delay: .45s; }
@keyframes eq { 0%, 100% { height: 4px; } 50% { height: 14px; } }
.who { color: var(--tg-theme-hint-color); }
.talking .who { color: var(--tg-theme-text-color); font-weight: 500; }
.error { display: none; margin-top: 8px; font-size: 12px; color: var(--tg-theme-destructive-text-color, #e5484d); }
.stop { margin-top: 10px; width: 100%; border: 0; border-radius: 8px; padding: 7px 0; font: 600 13px -apple-system, system-ui, sans-serif; color: var(--tg-theme-destructive-text-color, #e5484d); background: var(--tg-theme-secondary-bg-color); cursor: pointer; }
.ended .stop { display: none; }
.stop:disabled { opacity: .5; cursor: default; }
</style>
</head>
<body>
<div id="live" class="live">
  <div class="head">
    <div class="dot"><b></b><i></i></div>
    <div>
      <div id="headline" class="headline"></div>
      <div id="sub" class="sub"></div>
    </div>
    <div id="clock" class="clock"></div>
  </div>
  <div id="now" class="now"><div class="bars"><span></span><span></span><span></span><span></span></div><div id="who" class="who"></div></div>
  <div id="error" class="error"></div>
  <button id="stop" class="stop">Stop transcript</button>
</div>
<script>
var state = null;
var timer = null;

function parse() {
  try { return JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) { return null; }
}

function duration(s) {
  s = Math.max(0, s);
  var m = Math.floor(s / 60);
  return m >= 60 ? Math.floor(m / 60) + ':' + ('0' + (m % 60)).slice(-2) + ':' + ('0' + (s % 60)).slice(-2) : m + ':' + ('0' + (s % 60)).slice(-2);
}

function tick() {
  if (!state) return;
  var end = state.state === 'live' ? Math.floor(Date.now() / 1000) : (state.ended || state.started);
  document.getElementById('clock').textContent = duration(end - (state.started || end));
}

function render() {
  state = parse() || { state: 'live', title: '', speakers: 0, lines: 0 };
  var live = state.state === 'live';
  document.getElementById('live').className = 'live' + (live ? '' : ' ended');
  document.getElementById('headline').textContent = (live ? 'Live transcript' : 'Transcript') + (state.title ? ' · ' + state.title : '');
  var parts = [];
  if (state.speakers) parts.push(state.speakers + (state.speakers === 1 ? ' speaker' : ' speakers'));
  parts.push(state.lines ? state.lines + (state.lines === 1 ? ' message' : ' messages') : (live ? 'Listening…' : 'Nothing was said'));
  if (!live) parts.push('ended');
  document.getElementById('sub').textContent = parts.join(' · ');
  var now = document.getElementById('now');
  now.className = 'now' + (state.speaking ? ' talking' : '');
  document.getElementById('who').textContent = state.speaking ? state.speaking + ' is speaking' : 'Waiting for someone to speak';
  var error = document.getElementById('error');
  error.style.display = state.error ? 'block' : 'none';
  error.textContent = state.error || '';
  if (live && !timer) timer = setInterval(tick, 1000);
  if (!live && timer) { clearInterval(timer); timer = null; }
  tick();
}

document.getElementById('stop').addEventListener('click', function () {
  var button = document.getElementById('stop');
  button.disabled = true;
  TelegramWidget.request('live:stop').then(function () {}, function () { button.disabled = false; });
});
TelegramWidget.onEvent('chatDataChanged', render);
render();
TelegramWidget.ready();
</script>
</body>
</html>
"""#
}
