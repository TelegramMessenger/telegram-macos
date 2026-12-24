import Foundation

enum ExportViewerPage {
    static let configurationPlaceholder = "__TGX_CONFIGURATION__"

    static func html(configuration: String) -> String {
        let safe = configuration.replacingOccurrences(of: "<", with: "\\u003c", options: .literal)
        return template.replacingOccurrences(of: configurationPlaceholder, with: safe)
    }

    static let template: String = head + style + body + script

    private static let head = #"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' file:; style-src 'unsafe-inline'; img-src blob: data:; media-src blob: data:; font-src blob: data:; frame-src 'self'; form-action 'none'; base-uri 'none'">
<meta name="color-scheme" content="light dark">
<title>Telegram Export</title>

"""#

    private static let style = #"""
<style>
:root {
  --bg: #eef1f5;
  --card: #ffffff;
  --text: #0f1419;
  --muted: #6b7380;
  --line: rgba(15, 20, 25, 0.1);
  --accent: #2f8cf0;
  --error: #e0383e;
  --field: #f2f4f7;
  --bar: rgba(255, 255, 255, 0.94);
  --shadow: 0 12px 40px rgba(15, 30, 60, 0.12), 0 1px 3px rgba(15, 30, 60, 0.08);
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0f1115;
    --card: #1a1d23;
    --text: #f2f4f7;
    --muted: #959ba5;
    --line: rgba(255, 255, 255, 0.09);
    --accent: #4f9ff2;
    --error: #ff6b6b;
    --field: #252931;
    --bar: rgba(26, 29, 35, 0.96);
    --shadow: 0 12px 40px rgba(0, 0, 0, 0.45), 0 1px 3px rgba(0, 0, 0, 0.3);
  }
}
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; }
body { background: var(--bg); color: var(--text); font: 15px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; -webkit-font-smoothing: antialiased; }
[hidden] { display: none !important; }
button { font-family: inherit; }
.lock { min-height: 100%; display: flex; align-items: center; justify-content: center; padding: 24px 16px; }
.card { width: 100%; max-width: 380px; background: var(--card); border-radius: 20px; box-shadow: var(--shadow); padding: 36px 30px 24px; text-align: center; }
.glyph { width: 76px; height: 76px; margin: 0 auto 18px; border-radius: 50%; background: linear-gradient(160deg, #56aaf8, #2a7be0); display: flex; align-items: center; justify-content: center; box-shadow: 0 8px 20px rgba(42, 123, 224, 0.32); }
.glyph svg { width: 34px; height: 34px; display: block; }
h1 { font-size: 22px; font-weight: 600; margin: 0 0 8px; letter-spacing: -0.01em; }
.hint { color: var(--muted); margin: 0 0 22px; font-size: 14px; }
.field { position: relative; }
.field input { width: 100%; height: 46px; border-radius: 12px; border: 1.5px solid transparent; background: var(--field); color: var(--text); font: 17px/1 ui-monospace, "SF Mono", Menlo, Consolas, monospace; padding: 0 48px 0 14px; letter-spacing: 0.06em; outline: none; transition: border-color 0.15s, background 0.15s; }
.field input::placeholder { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif; letter-spacing: 0; color: var(--muted); }
.field input:focus { border-color: var(--accent); background: var(--card); }
.field input.invalid { border-color: var(--error); animation: shake 0.35s; }
.reveal { position: absolute; right: 6px; top: 6px; width: 34px; height: 34px; border: 0; border-radius: 8px; background: transparent; color: var(--muted); cursor: pointer; display: flex; align-items: center; justify-content: center; padding: 0; }
.reveal:hover { color: var(--text); }
.reveal svg { width: 20px; height: 20px; }
.reveal[aria-pressed="true"] .slash { display: block; }
.slash { display: none; }
.primary { margin-top: 14px; width: 100%; height: 46px; border: 0; border-radius: 12px; background: var(--accent); color: #ffffff; font-size: 16px; font-weight: 600; cursor: pointer; }
.primary:disabled { opacity: 0.7; cursor: default; }
.progress { height: 3px; margin: 14px 0 0; border-radius: 3px; background: var(--line); overflow: hidden; visibility: hidden; }
.progress.active { visibility: visible; }
.progress span { display: block; height: 100%; width: 40%; background: var(--accent); border-radius: 3px; animation: slide 1.1s ease-in-out infinite; }
.error { min-height: 20px; margin: 10px 0 0; color: var(--error); font-size: 14px; }
.foot { margin: 16px 0 0; padding-top: 14px; border-top: 1px solid var(--line); color: var(--muted); font-size: 12.5px; }
@keyframes shake { 0%, 100% { transform: translateX(0); } 20%, 60% { transform: translateX(-6px); } 40%, 80% { transform: translateX(6px); } }
@keyframes slide { 0% { transform: translateX(-100%); } 100% { transform: translateX(250%); } }
.app { position: fixed; top: 0; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; }
.toolbar { height: 48px; flex: 0 0 48px; display: flex; align-items: center; padding: 0 8px; background: var(--bar); border-bottom: 1px solid var(--line); }
.tool { height: 32px; border: 0; border-radius: 8px; background: transparent; color: var(--text); font-size: 14px; font-weight: 500; padding: 0 10px; margin-left: 4px; cursor: pointer; display: inline-flex; align-items: center; white-space: nowrap; }
.tool:hover { background: var(--field); }
.tool:disabled { opacity: 0.3; cursor: default; background: transparent; }
.tool svg { width: 18px; height: 18px; display: block; }
.tool.icon { width: 34px; padding: 0; justify-content: center; margin-left: 0; }
.tool .label { margin-left: 6px; }
.title { flex: 1; min-width: 0; font-weight: 600; font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; padding: 0 8px; }
.activity { font-size: 12.5px; color: var(--muted); padding: 0 8px; white-space: nowrap; font-variant-numeric: tabular-nums; }
.stage { position: relative; flex: 1; min-height: 0; background: var(--bg); }
.stage .view { position: absolute; top: 0; left: 0; width: 100%; height: 100%; border: 0; display: block; background: transparent; }
.files { position: absolute; top: 0; left: 0; right: 0; bottom: 0; overflow: auto; padding: 24px 16px 40px; }
.files-inner { max-width: 880px; margin: 0 auto; }
.files h2 { margin: 0; font-size: 20px; font-weight: 600; }
.summary { color: var(--muted); font-size: 13px; margin: 4px 0 14px; }
.filter { width: 100%; height: 38px; border-radius: 10px; border: 1px solid var(--line); background: var(--card); color: var(--text); padding: 0 12px; font: inherit; margin-bottom: 12px; outline: none; }
.filter:focus { border-color: var(--accent); }
.list { list-style: none; margin: 0; padding: 0; background: var(--card); border-radius: 14px; box-shadow: 0 1px 3px rgba(15, 30, 60, 0.08); overflow: hidden; }
.row { display: flex; align-items: center; padding: 9px 12px 9px 14px; border-top: 1px solid var(--line); }
.row:first-child { border-top: 0; }
.kind { flex: 0 0 42px; height: 28px; line-height: 28px; border-radius: 7px; background: var(--field); color: var(--muted); font-size: 10px; font-weight: 700; text-align: center; text-transform: uppercase; margin-right: 12px; overflow: hidden; letter-spacing: 0.02em; }
.name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 14px; }
.name .dir { color: var(--muted); }
.size { color: var(--muted); font-size: 12.5px; margin: 0 6px 0 12px; white-space: nowrap; font-variant-numeric: tabular-nums; }
.row .tool { color: var(--accent); }
.more { margin: 14px auto 0; display: block; color: var(--accent); }
.empty { color: var(--muted); text-align: center; padding: 24px; }
.notice { position: absolute; top: 0; left: 0; right: 0; bottom: 0; display: flex; align-items: center; justify-content: center; padding: 24px; text-align: center; color: var(--muted); }
.toast { position: fixed; left: 50%; bottom: 24px; transform: translateX(-50%); background: rgba(20, 22, 26, 0.88); color: #ffffff; padding: 10px 16px; border-radius: 10px; font-size: 14px; opacity: 0; transition: opacity 0.2s; pointer-events: none; max-width: calc(100% - 32px); z-index: 10; }
.toast.shown { opacity: 1; }
@media (max-width: 520px) { .tool .label { display: none; } .size { display: none; } }
</style>
</head>

"""#

    private static let body = #"""
<body>
<main class="lock" id="lock">
<form class="card" id="unlock" autocomplete="off" novalidate>
<div class="glyph" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="4.5" y="10.5" width="15" height="10" rx="2.5"></rect><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"></path><circle cx="12" cy="15.5" r="1.4" fill="#ffffff" stroke="none"></circle></svg></div>
<h1>Telegram Export</h1>
<p class="hint">This export is encrypted. Enter the password Telegram showed when it was created.</p>
<noscript><p class="error">Open this file in a web browser with JavaScript turned on, such as Safari, Chrome or Firefox.</p></noscript>
<div class="field">
<input id="password" type="password" autocomplete="off" autocapitalize="off" autocorrect="off" spellcheck="false" placeholder="Password" aria-label="Password" aria-describedby="error">
<button type="button" class="reveal" id="reveal" aria-label="Show password" aria-pressed="false" title="Show password"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"></path><circle cx="12" cy="12" r="3"></circle><path class="slash" d="M4 4l16 16"></path></svg></button>
</div>
<button type="submit" class="primary" id="open">Open</button>
<div class="progress" id="progress" aria-hidden="true"><span></span></div>
<p class="error" id="error" role="alert" aria-live="assertive"></p>
<p class="foot">The export is decrypted in this browser. Nothing is uploaded anywhere.</p>
</form>
</main>
<div class="app" id="app" hidden>
<header class="toolbar">
<button class="tool icon" id="back" type="button" title="Back" aria-label="Back" disabled><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 18l-6-6 6-6"></path></svg></button>
<div class="title" id="title"></div>
<span class="activity" id="activity" role="status" hidden></span>
<button class="tool" id="files-button" type="button" title="All Files"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7.5A2.5 2.5 0 0 1 5.5 5H9l2 2h7.5A2.5 2.5 0 0 1 21 9.5v8a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"></path></svg><span class="label">All Files</span></button>
<button class="tool" id="lock-button" type="button" title="Lock"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="11" width="14" height="9" rx="2"></rect><path d="M8.5 11V8a3.5 3.5 0 0 1 7 0v3"></path></svg><span class="label">Lock</span></button>
</header>
<div class="stage" id="stage">
<section class="files" id="files" hidden>
<div class="files-inner">
<h2>All Files</h2>
<div class="summary" id="summary"></div>
<input class="filter" id="filter" type="search" placeholder="Filter by name" aria-label="Filter by name" autocomplete="off" spellcheck="false">
<ul class="list" id="list"></ul>
<div class="empty" id="empty" hidden>No files match.</div>
<button class="tool more" id="more" type="button" hidden>Show More</button>
</div>
</section>
<div class="notice" id="notice" hidden></div>
</div>
</div>
<div class="toast" id="toast"></div>
<script type="application/json" id="tgx-config">__TGX_CONFIGURATION__</script>

"""#

    private static let script = #"""
<script>
(function () {
  "use strict";
  var MAGIC = [84, 71, 88, 49];
  var CHECK_LABEL = "TGX1 password check";
  var TAG_LENGTH = 32;
  var MAX_SCRIPTS = 4;
  var READ_AHEAD = 6;
  var LIST_BATCH = 400;
  var LARGE_FILE = 2 * 1024 * 1024;
  var TYPES = {
    jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png", gif: "image/gif", webp: "image/webp", bmp: "image/bmp", svg: "image/svg+xml", ico: "image/x-icon", heic: "image/heic", avif: "image/avif",
    mp4: "video/mp4", m4v: "video/mp4", mov: "video/quicktime", webm: "video/webm", ogv: "video/ogg",
    mp3: "audio/mpeg", m4a: "audio/mp4", aac: "audio/aac", ogg: "audio/ogg", oga: "audio/ogg", opus: "audio/ogg", wav: "audio/wav", flac: "audio/flac",
    pdf: "application/pdf", json: "application/json", txt: "text/plain", css: "text/css", js: "text/javascript", html: "text/html", htm: "text/html"
  };
  var TEXT = {
    open: "Open",
    unlocking: "Unlocking…",
    empty: "Enter the password.",
    wrong: "Wrong password. Check it and try again.",
    missing: "Part of the export is missing. Keep the “data” folder next to this file.",
    damaged: "This export is damaged and can't be opened.",
    partDamaged: "Part of the export is damaged and couldn't be decrypted.",
    noCrypto: "This browser can't decrypt the export. Open the file in a current version of Safari, Chrome, Firefox or Edge.",
    noFile: "This file isn't included in the export.",
    allFiles: "All Files",
    decrypting: "Decrypting… ",
    files: " files · ",
    of: " of ",
    more: "Show More",
    download: "Download",
    show: "Show password",
    hide: "Hide password"
  };
  var byId = function (id) { return document.getElementById(id); };
  var ui = {
    lock: byId("lock"), form: byId("unlock"), password: byId("password"), reveal: byId("reveal"), open: byId("open"), progress: byId("progress"), error: byId("error"),
    app: byId("app"), back: byId("back"), title: byId("title"), activity: byId("activity"), filesButton: byId("files-button"), lockButton: byId("lock-button"),
    stage: byId("stage"), files: byId("files"), filter: byId("filter"), summary: byId("summary"), list: byId("list"), empty: byId("empty"), more: byId("more"), notice: byId("notice"), toast: byId("toast")
  };
  var config = null;
  try {
    config = JSON.parse(byId("tgx-config").textContent);
  } catch (error) {
    config = null;
  }
  var subtle = window.crypto && window.crypto.subtle ? window.crypto.subtle : null;
  var state = null;
  var received = {};
  var inflight = {};
  var jobs = [];
  var running = 0;
  var operations = {};
  var operationSeed = 0;
  var toastTimer = 0;
  var filterTimer = 0;

  function ViewerError(kind, chunk) {
    this.name = "ViewerError";
    this.kind = kind;
    this.chunk = chunk;
    this.message = kind;
  }
  ViewerError.prototype = Object.create(Error.prototype);
  ViewerError.prototype.constructor = ViewerError;

  function noop() {}
  function has(object, key) { return Object.prototype.hasOwnProperty.call(object, key); }
  function each(list, callback) { Array.prototype.slice.call(list).forEach(callback); }
  function remove(node) { if (node && node.parentNode) { node.parentNode.removeChild(node); } }
  function nfc(text) { return typeof text.normalize === "function" ? text.normalize("NFC") : text; }
  function extension(path) { var match = /\.([^.\/]+)$/.exec(path); return match ? match[1].toLowerCase() : ""; }
  function basename(path) { var at = path.lastIndexOf("/"); return at < 0 ? path : path.slice(at + 1); }
  function dirname(path) { var at = path.lastIndexOf("/"); return at < 0 ? "" : path.slice(0, at); }
  function isPage(path) { var ext = extension(path); return ext === "html" || ext === "htm"; }
  function typeOf(path) { return TYPES[extension(path)] || "application/octet-stream"; }
  function formatSize(bytes) {
    if (bytes < 1024) { return bytes + " B"; }
    var units = ["KB", "MB", "GB", "TB"];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) { value /= 1024; unit += 1; }
    return (value >= 100 ? Math.round(value) : value.toFixed(1)) + " " + units[unit];
  }
  function hexBytes(hex) {
    var out = new Uint8Array(hex.length >> 1);
    for (var i = 0; i < out.length; i++) { out[i] = parseInt(hex.substr(i * 2, 2), 16); }
    return out;
  }
  function decodeBase64(text) {
    if (typeof Uint8Array.fromBase64 === "function") {
      try { return Uint8Array.fromBase64(text); } catch (error) { throw new ViewerError("damaged"); }
    }
    var binary;
    try { binary = atob(text); } catch (error) { throw new ViewerError("damaged"); }
    var out = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) { out[i] = binary.charCodeAt(i); }
    return out;
  }
  function concatBytes(parts, size) {
    var out = new Uint8Array(size);
    var offset = 0;
    for (var i = 0; i < parts.length; i++) { out.set(parts[i], offset); offset += parts[i].length; }
    return out;
  }
  function utf8(bytes) { return new TextDecoder("utf-8").decode(bytes); }

  window.tgx = function (id, n, data) {
    var key = String(id) + "." + String(n);
    if (has(received, key) && received[key] === null && typeof data === "string") { received[key] = data; }
  };

  function chunkPath(id, n) { return "data/" + id.slice(0, 2) + "/" + id + "." + n + ".js"; }

  function loadChunk(id, n) {
    var key = id + "." + n;
    if (has(inflight, key)) { return inflight[key]; }
    var promise = new Promise(function (resolve, reject) {
      jobs.push({ id: id, n: n, key: key, resolve: resolve, reject: reject });
      pump();
    });
    inflight[key] = promise;
    var clear = function () { delete inflight[key]; };
    promise.then(clear, clear);
    return promise;
  }

  function pump() {
    while (running < MAX_SCRIPTS && jobs.length > 0) { runJob(jobs.shift()); }
  }

  function runJob(job) {
    running += 1;
    received[job.key] = null;
    var node = document.createElement("script");
    var finish = function (failed) {
      node.onload = null;
      node.onerror = null;
      remove(node);
      var data = received[job.key];
      delete received[job.key];
      running -= 1;
      if (failed) {
        job.reject(new ViewerError("missing", job.n));
      } else if (typeof data !== "string") {
        job.reject(new ViewerError("damaged", job.n));
      } else {
        job.resolve(data);
      }
      pump();
    };
    node.onload = function () { finish(false); };
    node.onerror = function () { finish(true); };
    node.src = chunkPath(job.id, job.n);
    document.head.appendChild(node);
  }

  function openChunk(keys, id, n, isLast, text) {
    var bytes;
    try { bytes = decodeBase64(text); } catch (error) { return Promise.reject(new ViewerError("damaged", n)); }
    if (bytes.length < 16 + TAG_LENGTH) { return Promise.reject(new ViewerError("damaged", n)); }
    var tagStart = bytes.length - TAG_LENGTH;
    var signed = new Uint8Array(33 + tagStart);
    signed.set(MAGIC, 0);
    signed.set(keys.exportId, 4);
    signed.set(hexBytes(id), 20);
    signed[28] = (n >>> 24) & 255;
    signed[29] = (n >>> 16) & 255;
    signed[30] = (n >>> 8) & 255;
    signed[31] = n & 255;
    signed[32] = isLast ? 1 : 0;
    signed.set(bytes.subarray(0, tagStart), 33);
    return subtle.verify("HMAC", keys.mac, bytes.subarray(tagStart), signed).then(function (valid) {
      if (!valid) { throw new ViewerError("auth", n); }
      for (var i = 8; i < 16; i++) { if (bytes[i] !== 0) { throw new ViewerError("damaged", n); } }
      return subtle.decrypt({ name: "AES-CTR", counter: bytes.slice(0, 16), length: 64 }, keys.enc, bytes.subarray(16, tagStart));
    }).then(function (plain) {
      return new Uint8Array(plain);
    });
  }

  function readChunks(keys, file, onChunk, onProgress) {
    return new Promise(function (resolve, reject) {
      var total = file.chunks;
      var next = 0;
      var delivered = 0;
      var active = 0;
      var ready = {};
      var failed = false;
      if (!(total >= 1)) { reject(new ViewerError("damaged", 0)); return; }
      var deliver = function () {
        while (has(ready, delivered)) {
          var part = ready[delivered];
          delete ready[delivered];
          onChunk(part, delivered);
          delivered += 1;
          if (onProgress) { onProgress(delivered / total); }
        }
        if (delivered === total) { resolve(); }
      };
      var launch = function () {
        while (!failed && active < 3 && next < total && next - delivered < READ_AHEAD) {
          (function (n) {
            active += 1;
            loadChunk(file.id, n).then(function (text) {
              return openChunk(keys, file.id, n, n === total - 1, text);
            }).then(function (part) {
              active -= 1;
              if (failed) { return; }
              ready[n] = part;
              deliver();
              launch();
            }, function (error) {
              active -= 1;
              if (!failed) { failed = true; reject(error instanceof ViewerError ? error : new ViewerError("damaged", n)); }
            });
          })(next);
          next += 1;
        }
      };
      launch();
    });
  }

  function readBytes(file, onProgress) {
    var parts = [];
    var size = 0;
    return readChunks(state.keys, file, function (part) { parts.push(part); size += part.length; }, onProgress).then(function () {
      if (size !== file.size) { throw new ViewerError("damaged"); }
      return concatBytes(parts, size);
    });
  }

  function readText(file) {
    if (!has(state.texts, file.path)) {
      var promise = readBytes(file).then(utf8);
      state.texts[file.path] = promise;
      promise.then(noop, function () { delete state.texts[file.path]; });
    }
    return state.texts[file.path];
  }

  function readBlob(file, onProgress) {
    var type = typeOf(file.path);
    var blob = null;
    var pending = [];
    var size = 0;
    return readChunks(state.keys, file, function (part) {
      size += part.length;
      pending.push(part);
      if (pending.length >= 4) {
        blob = new Blob(blob ? [blob].concat(pending) : pending, { type: type });
        pending = [];
      }
    }, onProgress).then(function () {
      if (size !== file.size) { throw new ViewerError("damaged"); }
      return new Blob(blob ? [blob].concat(pending) : pending, { type: type });
    });
  }

  function refreshActivity() {
    var keys = Object.keys(operations);
    if (keys.length === 0) { ui.activity.hidden = true; ui.activity.textContent = ""; return; }
    var sum = 0;
    keys.forEach(function (key) { sum += operations[key]; });
    ui.activity.hidden = false;
    ui.activity.textContent = TEXT.decrypting + Math.floor((sum / keys.length) * 100) + "%";
  }

  function track(file, always) {
    if (!always && file.size < LARGE_FILE) { return { update: noop, done: noop }; }
    var id = ++operationSeed;
    operations[id] = 0;
    refreshActivity();
    return {
      update: function (fraction) { if (has(operations, id)) { operations[id] = fraction; refreshActivity(); } },
      done: function () { delete operations[id]; refreshActivity(); }
    };
  }

  function newScope() { return { urls: {}, made: [], dead: false }; }

  function retire(scope) {
    if (!scope || scope.dead) { return; }
    scope.dead = true;
    var made = scope.made;
    scope.made = [];
    setTimeout(function () { made.forEach(function (url) { URL.revokeObjectURL(url); }); }, 1000);
  }

  function blobUrl(file) {
    var scope = state.scope;
    if (!has(scope.urls, file.path)) {
      var tracker = track(file, false);
      scope.urls[file.path] = readBlob(file, tracker.update).then(function (blob) {
        tracker.done();
        var url = URL.createObjectURL(blob);
        if (scope.dead) {
          setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
        } else {
          scope.made.push(url);
        }
        return url;
      }, function (error) {
        tracker.done();
        delete scope.urls[file.path];
        throw error;
      });
    }
    return scope.urls[file.path];
  }

  function messageFor(error) {
    if (error && error.kind === "missing") { return TEXT.missing; }
    return TEXT.partDamaged;
  }

  function toast(text) {
    ui.toast.textContent = text;
    ui.toast.classList.add("shown");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { ui.toast.classList.remove("shown"); }, 3200);
  }

  function pageToast(win, text) {
    if (win && typeof win.ShowToast === "function") {
      try { win.ShowToast(text); return; } catch (error) {}
    }
    toast(text);
  }

  function saveFile(file, win) {
    var tracker = track(file, true);
    readBlob(file, tracker.update).then(function (blob) {
      tracker.done();
      var url = URL.createObjectURL(blob);
      var link = document.createElement("a");
      link.href = url;
      link.download = basename(file.path);
      link.rel = "noopener";
      link.style.display = "none";
      document.body.appendChild(link);
      link.click();
      remove(link);
      setTimeout(function () { URL.revokeObjectURL(url); }, 120000);
    }, function (error) {
      tracker.done();
      pageToast(win, messageFor(error));
    });
  }

  function splitRef(base, href) {
    var value = href == null ? "" : String(href).replace(/^\s+|\s+$/g, "");
    if (!value) { return { kind: "empty" }; }
    if (value.charAt(0) === "#") { return { kind: "fragment", fragment: value.slice(1) }; }
    if (/^(data|blob):/i.test(value)) { return { kind: "inline" }; }
    if (/^javascript:/i.test(value)) { return { kind: "script" }; }
    if (/^[a-zA-Z][a-zA-Z0-9+.\-]*:/.test(value) || value.slice(0, 2) === "//") { return { kind: "external" }; }
    var fragment = "";
    var hashAt = value.indexOf("#");
    if (hashAt >= 0) { fragment = value.slice(hashAt + 1); value = value.slice(0, hashAt); }
    var queryAt = value.indexOf("?");
    if (queryAt >= 0) { value = value.slice(0, queryAt); }
    var segments = value.charAt(0) === "/" || !base ? [] : base.split("/");
    value.split("/").forEach(function (segment) {
      if (!segment || segment === ".") { return; }
      if (segment === "..") { segments.pop(); return; }
      segments.push(segment.replace(/%23/g, "#").replace(/%25/g, "%"));
    });
    return { kind: "local", path: segments.join("/"), fragment: fragment };
  }

  function findFile(path) {
    if (!path) { return null; }
    var key = nfc(path);
    if (has(state.files, key)) { return state.files[key]; }
    if (path.indexOf("%") >= 0) {
      try {
        var decoded = nfc(decodeURIComponent(path));
        if (has(state.files, decoded)) { return state.files[decoded]; }
      } catch (error) {}
    }
    return null;
  }

  function rewriteCss(css, base) {
    var pattern = /url\(\s*(['"]?)([^'")]*?)\1\s*\)/gi;
    var values = {};
    var tasks = [];
    var match;
    while ((match = pattern.exec(css)) !== null) {
      var raw = match[2];
      if (has(values, raw)) { continue; }
      values[raw] = null;
      (function (raw) {
        var ref = splitRef(base, raw);
        if (ref.kind === "inline" || ref.kind === "fragment") { return; }
        var file = ref.kind === "local" ? findFile(ref.path) : null;
        if (!file) { values[raw] = "data:,"; return; }
        tasks.push(blobUrl(file).then(function (url) { values[raw] = url; }, function () { values[raw] = "data:,"; }));
      })(raw);
    }
    return Promise.all(tasks).then(function () {
      return css.replace(pattern, function (all, quote, raw) {
        var value = values[raw];
        return typeof value === "string" ? "url(\"" + value + "\")" : all;
      });
    });
  }

  function bridge(base) {
    var host = window.parent.TGXViewer;
    window.TGXViewer = host;
    window.TGXMedia = function (href, done) { host.media(window, base, href, done); };
    window.TGXFrame = function (frame, href) { host.frame(window, frame, base, href); };
    window.addEventListener("click", function (event) { host.click(event, window, base); }, false);
    document.addEventListener("DOMContentLoaded", function () { host.ready(window); }, false);
  }

  function buildPage(file) {
    return readBytes(file).then(function (bytes) {
      var doc = new DOMParser().parseFromString(utf8(bytes), "text/html");
      var base = dirname(file.path);
      var title = (doc.title || "").replace(/^\s+|\s+$/g, "");
      var tasks = [];
      var damaged = false;
      each(doc.querySelectorAll("base, meta[http-equiv]"), remove);
      each(doc.querySelectorAll("link"), function (link) {
        var rel = (link.getAttribute("rel") || "").toLowerCase().split(/\s+/);
        var ref = splitRef(base, link.getAttribute("href"));
        var target = rel.indexOf("stylesheet") >= 0 && ref.kind === "local" ? findFile(ref.path) : null;
        if (!target) { remove(link); return; }
        tasks.push(readText(target).then(function (css) {
          return rewriteCss(css, dirname(target.path));
        }).then(function (css) {
          var style = doc.createElement("style");
          style.textContent = css;
          if (link.parentNode) { link.parentNode.replaceChild(style, link); }
        }, function () {
          damaged = true;
          remove(link);
        }));
      });
      each(doc.querySelectorAll("script[src]"), function (node) {
        var ref = splitRef(base, node.getAttribute("src"));
        node.removeAttribute("src");
        var target = ref.kind === "local" ? findFile(ref.path) : null;
        if (!target) { remove(node); return; }
        tasks.push(readText(target).then(function (code) {
          node.textContent = code.replace(/<\/(script)/gi, "<\\/$1");
        }, function () {
          damaged = true;
          remove(node);
        }));
      });
      each(doc.querySelectorAll("img, video, audio, source, track, embed, input, object"), function (node) {
        node.removeAttribute("srcset");
        [["src", "data-tgx-src"], ["poster", "data-tgx-poster"], ["data", "data-tgx-src"]].forEach(function (pair) {
          if (!node.hasAttribute(pair[0])) { return; }
          var ref = splitRef(base, node.getAttribute(pair[0]));
          if (ref.kind === "inline") { return; }
          node.removeAttribute(pair[0]);
          var target = ref.kind === "local" ? findFile(ref.path) : null;
          if (target) { node.setAttribute(pair[1], target.path); }
        });
      });
      each(doc.querySelectorAll("iframe, frame"), function (node) {
        var ref = splitRef(base, node.getAttribute("src"));
        node.removeAttribute("src");
        node.removeAttribute("srcdoc");
        var target = ref.kind === "local" ? findFile(ref.path) : null;
        if (target && isPage(target.path)) {
          node.setAttribute("data-tgx-frame", target.path);
          if (ref.fragment) { node.setAttribute("data-tgx-fragment", ref.fragment); }
        }
      });
      each(doc.querySelectorAll("style"), function (node) {
        if (/url\(/i.test(node.textContent)) {
          tasks.push(rewriteCss(node.textContent, base).then(function (css) { node.textContent = css; }));
        }
      });
      each(doc.querySelectorAll("[style]"), function (node) {
        var value = node.getAttribute("style");
        if (/url\(/i.test(value)) {
          tasks.push(rewriteCss(value, base).then(function (css) { node.setAttribute("style", css); }));
        }
      });
      return Promise.all(tasks).then(function () {
        var head = doc.head || doc.documentElement;
        var helper = doc.createElement("style");
        helper.textContent = "img[data-tgx-src]{background:rgba(127,127,127,0.14)}";
        head.insertBefore(helper, head.firstChild);
        var script = doc.createElement("script");
        script.textContent = "(" + bridge.toString() + ")(" + JSON.stringify(base).replace(/</g, "\\u003c") + ");";
        head.insertBefore(script, head.firstChild);
        return { title: title, damaged: damaged, html: "<!DOCTYPE html>\n" + doc.documentElement.outerHTML };
      });
    });
  }

  function scrollToFragment(win, fragment) {
    if (!win || !fragment) { return; }
    var match = /^go_to_message(\d+)$/.exec(fragment);
    if (match && typeof win.GoToMessage === "function") {
      try { win.GoToMessage(parseInt(match[1], 10)); } catch (error) {}
      return;
    }
    var doc = win.document;
    var target = doc.getElementById(fragment) || doc.getElementsByName(fragment)[0];
    if (target && target.scrollIntoView) { target.scrollIntoView(); }
  }

  function afterLoad(frame, fragment) {
    if (!fragment) { return; }
    var handler = function () {
      frame.removeEventListener("load", handler);
      scrollToFragment(frame.contentWindow, fragment);
    };
    frame.addEventListener("load", handler);
  }

  function freshFrame(frame) {
    var hasFragment = false;
    try { hasFragment = !!(frame.contentWindow && frame.contentWindow.location.hash); } catch (error) { hasFragment = false; }
    if (!hasFragment || !frame.parentNode) { return frame; }
    var copy = frame.ownerDocument.createElement("iframe");
    each(frame.attributes, function (attribute) {
      if (attribute.name !== "src" && attribute.name !== "srcdoc") { copy.setAttribute(attribute.name, attribute.value); }
    });
    frame.parentNode.replaceChild(copy, frame);
    return copy;
  }

  function renderFrame(frame, file, fragment) {
    var generation = state.generation;
    buildPage(file).then(function (page) {
      if (generation !== state.generation) { return; }
      var target = freshFrame(frame);
      afterLoad(target, fragment);
      target.srcdoc = page.html;
      if (page.damaged) { toast(TEXT.partDamaged); }
    }, function (error) {
      if (generation !== state.generation) { return; }
      pageToast(frame.ownerDocument.defaultView, messageFor(error));
    });
  }

  function findNamedFrame(doc, name) {
    var frames = doc.getElementsByTagName("iframe");
    for (var i = 0; i < frames.length; i++) {
      if (frames[i].getAttribute("name") === name || frames[i].id === name) { return frames[i]; }
    }
    return null;
  }

  function hashFor(file, fragment) {
    return "#/p/" + file.id + (fragment ? "/" + encodeURIComponent(fragment) : "");
  }

  function unmount() {
    if (state.frame) { remove(state.frame); state.frame = null; }
  }

  function mount(page, fragment) {
    var frame = document.createElement("iframe");
    frame.className = "view";
    frame.setAttribute("title", page.title || "Telegram Export");
    afterLoad(frame, fragment);
    frame.srcdoc = page.html;
    var old = state.frame;
    ui.stage.insertBefore(frame, ui.stage.firstChild);
    remove(old);
    state.frame = frame;
  }

  function notice(text) {
    ui.notice.textContent = text;
    ui.notice.hidden = !text;
  }

  function showPage(file, fragment) {
    var generation = ++state.generation;
    var previous = state.scope;
    state.scope = newScope();
    ui.files.hidden = true;
    notice("");
    ui.title.textContent = basename(file.path);
    buildPage(file).then(function (page) {
      if (generation !== state.generation) { return; }
      ui.title.textContent = page.title || basename(file.path);
      mount(page, fragment);
      retire(previous);
      if (page.damaged) { toast(TEXT.partDamaged); }
    }, function (error) {
      if (generation !== state.generation) { return; }
      unmount();
      retire(previous);
      notice(messageFor(error));
    });
  }

  function fileRow(file) {
    var row = document.createElement("li");
    row.className = "row";
    var kind = document.createElement("span");
    kind.className = "kind";
    kind.textContent = extension(file.path).slice(0, 4) || "file";
    var name = document.createElement("span");
    name.className = "name";
    name.title = file.path;
    var dir = dirname(file.path);
    if (dir) {
      var dirNode = document.createElement("span");
      dirNode.className = "dir";
      dirNode.textContent = dir + "/";
      name.appendChild(dirNode);
    }
    name.appendChild(document.createTextNode(basename(file.path)));
    var size = document.createElement("span");
    size.className = "size";
    size.textContent = formatSize(file.size);
    row.appendChild(kind);
    row.appendChild(name);
    row.appendChild(size);
    if (isPage(file.path)) {
      row.appendChild(button(TEXT.open, function () { go(hashFor(file, "")); }));
    }
    row.appendChild(button(TEXT.download, function () { saveFile(file, null); }));
    return row;
  }

  function button(label, action) {
    var node = document.createElement("button");
    node.type = "button";
    node.className = "tool";
    node.textContent = label;
    node.addEventListener("click", action);
    return node;
  }

  function appendRows() {
    var fragment = document.createDocumentFragment();
    var end = Math.min(state.listed.length, state.shown + LIST_BATCH);
    for (var i = state.shown; i < end; i++) { fragment.appendChild(fileRow(state.listed[i])); }
    state.shown = end;
    ui.list.appendChild(fragment);
    ui.list.hidden = state.listed.length === 0;
    ui.empty.hidden = state.listed.length !== 0;
    ui.more.hidden = state.shown >= state.listed.length;
    ui.more.textContent = TEXT.more + " (" + (state.listed.length - state.shown) + ")";
  }

  function renderFileList() {
    var query = nfc(ui.filter.value.replace(/^\s+|\s+$/g, "").toLowerCase());
    state.listed = query ? state.list.filter(function (file) { return file.lower.indexOf(query) >= 0; }) : state.list;
    state.shown = 0;
    ui.summary.textContent = (query ? state.listed.length + TEXT.of : "") + state.list.length + TEXT.files + formatSize(state.totalSize);
    ui.list.textContent = "";
    appendRows();
  }

  function showFiles() {
    state.generation += 1;
    unmount();
    retire(state.scope);
    state.scope = newScope();
    notice("");
    ui.title.textContent = TEXT.allFiles;
    ui.files.hidden = false;
    renderFileList();
  }

  function depth() {
    return history.state && typeof history.state.tgx === "number" ? history.state.tgx : 0;
  }

  function currentTarget() {
    var hash = location.hash || "";
    if (hash === "#/files") { return { files: true }; }
    var match = /^#\/p\/([0-9a-f]{16})(?:\/(.*))?$/.exec(hash);
    if (match && has(state.byId, match[1]) && isPage(state.byId[match[1]].path)) {
      var fragment = "";
      if (match[2]) {
        try { fragment = decodeURIComponent(match[2]); } catch (error) { fragment = ""; }
      }
      return { file: state.byId[match[1]], fragment: fragment };
    }
    return null;
  }

  function replaceHash(hash) {
    try {
      history.replaceState({ tgx: depth() }, "", hash);
    } catch (error) {
      location.replace(hash);
    }
  }

  function route() {
    if (!state) { return; }
    var target = currentTarget();
    if (!target) {
      replaceHash(state.entry ? hashFor(state.entry, "") : "#/files");
      target = currentTarget();
    }
    if (location.hash === state.routed) { return; }
    state.routed = location.hash;
    ui.back.disabled = depth() < 1;
    if (target.files) {
      showFiles();
    } else {
      showPage(target.file, target.fragment);
    }
  }

  function go(hash) {
    if (location.hash === hash) {
      state.routed = null;
      route();
      return;
    }
    try {
      history.pushState({ tgx: depth() + 1 }, "", hash);
    } catch (error) {
      location.hash = hash;
      return;
    }
    route();
  }

  var viewer = {
    ready: function (win) {
      if (!state) { return; }
      var doc = win.document;
      var nodes = doc.querySelectorAll("[data-tgx-src], [data-tgx-poster]");
      var Observer = win.IntersectionObserver;
      if (!Observer) {
        each(nodes, viewer.lazy);
      } else {
        var observer = null;
        var callback = function (entries) {
          entries.forEach(function (entry) {
            if (entry.isIntersecting || entry.intersectionRatio > 0) {
              observer.unobserve(entry.target);
              viewer.lazy(entry.target);
            }
          });
        };
        try {
          observer = new Observer(callback, { root: doc, rootMargin: "800px 0px" });
        } catch (error) {
          observer = new Observer(callback, { rootMargin: "800px 0px" });
        }
        each(nodes, function (node) { observer.observe(node); });
      }
      each(doc.querySelectorAll("iframe[data-tgx-frame]"), function (frame) {
        var file = findFile(frame.getAttribute("data-tgx-frame"));
        var fragment = frame.getAttribute("data-tgx-fragment") || "";
        frame.removeAttribute("data-tgx-frame");
        frame.removeAttribute("data-tgx-fragment");
        if (file) { renderFrame(frame, file, fragment); }
      });
    },
    lazy: function (node) {
      if (!state) { return; }
      var scope = state.scope;
      [["data-tgx-src", "src"], ["data-tgx-poster", "poster"]].forEach(function (pair) {
        var path = node.getAttribute(pair[0]);
        if (!path) { return; }
        node.removeAttribute(pair[0]);
        var file = findFile(path);
        if (!file) { return; }
        blobUrl(file).then(function (url) {
          if (scope !== state.scope) { return; }
          node.setAttribute(pair[1], url);
          if (node.tagName === "SOURCE" && node.parentNode && typeof node.parentNode.load === "function") { node.parentNode.load(); }
        }, noop);
      });
    },
    media: function (win, base, href, done) {
      if (!state) { return; }
      var ref = splitRef(base, href);
      if (ref.kind === "inline") { done(href); return; }
      if (ref.kind !== "local") { return; }
      var file = findFile(ref.path);
      if (!file) { pageToast(win, TEXT.noFile); return; }
      var scope = state.scope;
      blobUrl(file).then(function (url) {
        if (scope === state.scope) { done(url); }
      }, function (error) {
        pageToast(win, messageFor(error));
      });
    },
    frame: function (win, frame, base, href) {
      if (!state) { return; }
      if (!frame.parentNode) {
        frame = (frame.id && win.document.getElementById(frame.id)) || (frame.getAttribute("name") && findNamedFrame(win.document, frame.getAttribute("name"))) || frame;
      }
      var ref = splitRef(base, href);
      if (ref.kind !== "local") { return; }
      var file = findFile(ref.path);
      if (!file) { pageToast(win, TEXT.noFile); return; }
      renderFrame(frame, file, ref.fragment);
    },
    click: function (event, win, base) {
      if (!state || event.defaultPrevented || event.button !== 0) { return; }
      var node = event.target;
      while (node && node.nodeType !== 1) { node = node.parentNode; }
      var anchor = node && typeof node.closest === "function" ? node.closest("a[href], area[href]") : null;
      if (!anchor) { return; }
      var href = anchor.getAttribute("href");
      var ref = splitRef(base, href);
      if (ref.kind === "external") {
        if (/^(https?:)?\/\//i.test(href.replace(/^\s+/, ""))) {
          anchor.setAttribute("target", "_blank");
          anchor.setAttribute("rel", "noopener noreferrer");
        }
        return;
      }
      if (ref.kind === "inline" || ref.kind === "script") { return; }
      event.preventDefault();
      if (ref.kind === "empty") { return; }
      if (ref.kind === "fragment") { scrollToFragment(win, ref.fragment); return; }
      var file = findFile(ref.path);
      if (!file) { pageToast(win, TEXT.noFile); return; }
      if (!isPage(file.path)) { saveFile(file, win); return; }
      var targetName = anchor.getAttribute("target") || "";
      var named = targetName && targetName.charAt(0) !== "_" ? findNamedFrame(win.document, targetName) : null;
      if (named) { renderFrame(named, file, ref.fragment); return; }
      if (win.frameElement && win.frameElement !== state.frame && targetName !== "_top" && targetName !== "_blank") {
        renderFrame(win.frameElement, file, ref.fragment);
        return;
      }
      go(hashFor(file, ref.fragment));
    }
  };
  window.TGXViewer = viewer;

  function fail(text, highlight) {
    ui.error.textContent = text;
    if (highlight) {
      ui.password.classList.remove("invalid");
      void ui.password.offsetWidth;
      ui.password.classList.add("invalid");
      ui.password.focus();
      ui.password.select();
    }
  }

  function setUnlocking(active) {
    ui.open.disabled = active;
    ui.password.disabled = active;
    ui.reveal.disabled = active;
    ui.open.textContent = active ? TEXT.unlocking : TEXT.open;
    if (active) { ui.progress.classList.add("active"); } else { ui.progress.classList.remove("active"); }
  }

  function validConfig(value) {
    return value && value.format === 1 && value.kdf && typeof value.kdf.salt === "string" && /^[0-9a-f]{64}$/.test(value.kdf.check || "") && value.kdf.iterations >= 1 && value.kdf.iterations <= 100000000 && /^[0-9a-f]{32}$/.test(value.export || "") && value.index && /^[0-9a-f]{16}$/.test(value.index.id || "") && value.index.chunks >= 1;
  }

  function expandLabel(key, label) {
    var bytes = new TextEncoder().encode(label);
    var info = new Uint8Array(bytes.length + 1);
    info.set(bytes, 0);
    info[bytes.length] = 1;
    return subtle.sign("HMAC", key, info);
  }

  function unlock(password) {
    var salt = null;
    return Promise.resolve().then(function () {
      salt = decodeBase64(config.kdf.salt);
      return subtle.importKey("raw", new TextEncoder().encode(nfc(password)), { name: "PBKDF2" }, false, ["deriveBits"]);
    }).then(function (base) {
      return subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt: salt, iterations: config.kdf.iterations }, base, 256);
    }).then(function (bits) {
      var master = new Uint8Array(bits);
      return subtle.importKey("raw", master, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]).then(function (expandKey) {
        master.fill(0);
        return Promise.all([expandLabel(expandKey, "TGX1 encryption key"), expandLabel(expandKey, "TGX1 authentication key")]);
      });
    }).then(function (material) {
      var encryption = new Uint8Array(material[0]);
      var authentication = new Uint8Array(material[1]);
      return Promise.all([
        subtle.importKey("raw", encryption, { name: "AES-CTR" }, false, ["decrypt"]),
        subtle.importKey("raw", authentication, { name: "HMAC", hash: "SHA-256" }, false, ["verify"])
      ]).then(function (keys) {
        encryption.fill(0);
        authentication.fill(0);
        return { enc: keys[0], mac: keys[1], exportId: hexBytes(config.export) };
      });
    }).then(function (keys) {
      var label = new TextEncoder().encode(CHECK_LABEL);
      var input = new Uint8Array(label.length + keys.exportId.length);
      input.set(label, 0);
      input.set(keys.exportId, label.length);
      return subtle.verify("HMAC", keys.mac, hexBytes(config.kdf.check), input).then(function (valid) {
        if (!valid) { throw new ViewerError("password", 0); }
        return keys;
      });
    }).then(function (keys) {
      var parts = [];
      var size = 0;
      return readChunks(keys, { id: config.index.id, chunks: config.index.chunks }, function (part) { parts.push(part); size += part.length; }).then(function () {
        var index;
        try { index = JSON.parse(utf8(concatBytes(parts, size))); } catch (error) { throw new ViewerError("damaged", 1); }
        if (!index || index.v !== 1 || !Array.isArray(index.files)) { throw new ViewerError("damaged", 1); }
        return { keys: keys, index: index };
      });
    });
  }

  function start(result) {
    var files = {};
    var byIdMap = {};
    var list = [];
    var total = 0;
    result.index.files.forEach(function (row) {
      if (!Array.isArray(row) || row.length < 4) { return; }
      var file = { path: String(row[0]), id: String(row[1]), size: Number(row[2]), chunks: Number(row[3]) };
      if (!/^[0-9a-f]{16}$/.test(file.id) || !(file.chunks >= 1)) { return; }
      file.lower = nfc(file.path.toLowerCase());
      files[nfc(file.path)] = file;
      byIdMap[file.id] = file;
      list.push(file);
      total += file.size;
    });
    list.sort(function (a, b) { return a.path < b.path ? -1 : (a.path > b.path ? 1 : 0); });
    state = {
      keys: result.keys, files: files, byId: byIdMap, list: list, totalSize: total,
      entry: result.index.entry && has(files, nfc(String(result.index.entry))) ? files[nfc(String(result.index.entry))] : null,
      generation: 0, scope: newScope(), texts: {}, frame: null, routed: null, listed: [], shown: 0
    };
    ui.password.value = "";
    ui.lock.hidden = true;
    ui.app.hidden = false;
    route();
  }

  ui.reveal.addEventListener("click", function () {
    var shown = ui.password.type === "text";
    ui.password.type = shown ? "password" : "text";
    ui.reveal.setAttribute("aria-pressed", shown ? "false" : "true");
    ui.reveal.setAttribute("aria-label", shown ? TEXT.show : TEXT.hide);
    ui.reveal.title = shown ? TEXT.show : TEXT.hide;
    ui.password.focus();
  });

  ui.password.addEventListener("input", function () {
    ui.password.classList.remove("invalid");
  });

  ui.form.addEventListener("submit", function (event) {
    event.preventDefault();
    if (!validConfig(config)) { fail(TEXT.damaged, false); return; }
    if (!subtle) { fail(TEXT.noCrypto, false); return; }
    var password = ui.password.value.replace(/^\s+|\s+$/g, "");
    if (!password) { fail(TEXT.empty, true); return; }
    ui.error.textContent = "";
    setUnlocking(true);
    unlock(password).then(function (result) {
      setUnlocking(false);
      start(result);
    }, function (error) {
      setUnlocking(false);
      if (error && error.kind === "password") {
        fail(TEXT.wrong, true);
      } else if (error && error.kind === "missing") {
        fail(TEXT.missing, false);
      } else {
        fail(TEXT.damaged, false);
      }
    });
  });

  ui.back.addEventListener("click", function () { history.back(); });
  ui.filesButton.addEventListener("click", function () { go("#/files"); });
  ui.lockButton.addEventListener("click", function () { location.reload(); });
  ui.more.addEventListener("click", appendRows);
  ui.filter.addEventListener("input", function () {
    clearTimeout(filterTimer);
    filterTimer = setTimeout(renderFileList, 120);
  });
  window.addEventListener("popstate", route);
  window.addEventListener("hashchange", route);

  if (!validConfig(config)) {
    fail(TEXT.damaged, false);
  } else if (!subtle) {
    fail(TEXT.noCrypto, false);
  }
  ui.password.focus();
})();
</script>
</body>
</html>

"""#
}
