import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const [fixtureJson, password, shots] = process.argv.slice(2);
if (!fixtureJson || !password || !shots) {
  console.error("usage: node chrome.mjs <fixture.json> <password> <screenshot dir>");
  process.exit(2);
}
const fixture = JSON.parse(fs.readFileSync(fixtureJson, "utf8"));
fs.mkdirSync(shots, { recursive: true });
const work = fs.mkdtempSync(path.join(path.dirname(fixtureJson), "chrome-run-"));
const downloads = path.join(work, "downloads");
fs.mkdirSync(downloads);

let passed = 0;
const failures = [];
function check(name, condition, detail) {
  if (condition) {
    passed += 1;
    console.log("  ok   " + name);
  } else {
    failures.push(name);
    console.log("  FAIL " + name + (detail !== undefined ? " — " + JSON.stringify(detail) : ""));
  }
}

class Connection {
  constructor(url) {
    this.socket = new WebSocket(url);
    this.seed = 0;
    this.pending = new Map();
    this.listeners = new Set();
  }
  async open() {
    await new Promise((resolve, reject) => {
      this.socket.onopen = resolve;
      this.socket.onerror = reject;
    });
    this.socket.onmessage = (event) => {
      const message = JSON.parse(event.data);
      if (message.id && this.pending.has(message.id)) {
        const { resolve, reject } = this.pending.get(message.id);
        this.pending.delete(message.id);
        if (message.error) {
          reject(new Error(message.error.message));
        } else {
          resolve(message.result);
        }
      } else {
        for (const listener of this.listeners) {
          listener(message);
        }
      }
    };
  }
  send(method, params = {}, sessionId) {
    const id = ++this.seed;
    this.socket.send(JSON.stringify({ id, method, params, sessionId }));
    return new Promise((resolve, reject) => this.pending.set(id, { resolve, reject }));
  }
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const userData = path.join(work, "profile");
const chrome = spawn(CHROME, [
  "--headless=new", "--remote-debugging-port=0", "--user-data-dir=" + userData, "--no-first-run", "--no-default-browser-check",
  "--disable-gpu", "--hide-scrollbars", "--mute-audio", "--autoplay-policy=no-user-gesture-required", "--window-size=1280,860", "about:blank"
], { stdio: ["ignore", "ignore", "pipe"] });
const endpoint = await new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error("Chrome did not start")), 20000);
  chrome.stderr.on("data", (data) => {
    const match = /DevTools listening on (ws:\/\/\S+)/.exec(String(data));
    if (match) {
      clearTimeout(timer);
      resolve(match[1]);
    }
  });
});
const cdp = new Connection(endpoint);
await cdp.open();
const consoleErrors = [];
const downloadEvents = new Map();
cdp.listeners.add((message) => {
  if (message.method === "Browser.downloadWillBegin") {
    downloadEvents.set(message.params.guid, { name: message.params.suggestedFilename, state: "started" });
  } else if (message.method === "Browser.downloadProgress") {
    const entry = downloadEvents.get(message.params.guid);
    if (entry) {
      entry.state = message.params.state;
    }
  } else if (message.method === "Runtime.exceptionThrown") {
    consoleErrors.push(message.params.exceptionDetails.exception ? message.params.exceptionDetails.exception.description : message.params.exceptionDetails.text);
  } else if (message.method === "Log.entryAdded" && message.params.entry.level === "error") {
    consoleErrors.push(message.params.entry.text + " " + (message.params.entry.url || ""));
  }
});
await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: downloads, eventsEnabled: true });

async function openPage() {
  const { targetId } = await cdp.send("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await cdp.send("Target.attachToTarget", { targetId, flatten: true });
  const call = (method, params) => cdp.send(method, params, sessionId);
  await call("Page.enable");
  await call("Runtime.enable");
  await call("Log.enable");
  await call("Emulation.setDeviceMetricsOverride", { width: 1280, height: 860, deviceScaleFactor: 1, mobile: false });
  const page = {
    call,
    async eval(expression) {
      const result = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
      if (result.exceptionDetails) {
        throw new Error(expression + ": " + (result.exceptionDetails.exception ? result.exceptionDetails.exception.description : result.exceptionDetails.text));
      }
      return result.result.value;
    },
    async waitFor(expression, timeout = 15000) {
      const end = Date.now() + timeout;
      let last;
      while (Date.now() < end) {
        try {
          last = await page.eval(expression);
          if (last) {
            return last;
          }
        } catch (error) {
          last = String(error);
        }
        await sleep(100);
      }
      return false;
    },
    async shot(name) {
      const { data } = await call("Page.captureScreenshot", { format: "png" });
      fs.writeFileSync(path.join(shots, name + ".png"), Buffer.from(data, "base64"));
    },
    async navigate(url) {
      await call("Page.navigate", { url });
    },
    async click(chain) {
      const point = await page.eval(`(${locate.toString()})(${JSON.stringify(chain)})`);
      if (!point) {
        throw new Error("element not found: " + chain.join(" > "));
      }
      for (const type of ["mouseMoved", "mousePressed", "mouseReleased"]) {
        await call("Input.dispatchMouseEvent", { type, x: point.x, y: point.y, button: "left", clickCount: 1 });
      }
      return point;
    },
    async type(text) {
      await call("Input.insertText", { text });
    }
  };
  return page;
}

function locate(chain) {
  let doc = document;
  let offsetX = 0;
  let offsetY = 0;
  for (let index = 0; index < chain.length; index++) {
    const node = doc.querySelector(chain[index]);
    if (!node) {
      return null;
    }
    if (index === chain.length - 1) {
      node.scrollIntoView({ block: "center", inline: "center" });
    }
    const rect = node.getBoundingClientRect();
    if (index === chain.length - 1) {
      return { x: offsetX + rect.left + Math.min(rect.width / 2, 40), y: offsetY + rect.top + Math.min(rect.height / 2, 20) };
    }
    offsetX += rect.left;
    offsetY += rect.top;
    doc = node.contentDocument;
    if (!doc) {
      return null;
    }
  }
  return null;
}

const frameDoc = `document.querySelector("iframe.view").contentDocument`;
const chatDoc = `${frameDoc}.getElementById("chat_frame").contentDocument`;

async function waitForDownload(name, timeout = 30000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    for (const entry of downloadEvents.values()) {
      if (entry.name === name && entry.state === "completed") {
        return fs.readFileSync(path.join(downloads, name));
      }
    }
    await sleep(100);
  }
  return null;
}

function viewerURL(folder) {
  return pathToFileURL(path.join(folder, "Telegram Export.html")).href;
}

async function unlock(page, folder, label) {
  await page.navigate(viewerURL(folder));
  await page.waitFor(`!!document.getElementById("password") && document.readyState === "complete"`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  return page.waitFor(`!document.getElementById("app").hidden && !!document.querySelector("iframe.view") && ${frameDoc} && ${frameDoc}.readyState === "complete" && !!${frameDoc}.body && ${frameDoc}.body.children.length > 0`, 20000);
}

async function fullExportScenario() {
  console.log("full export (" + path.basename(fixture.full) + ")");
  const page = await openPage();
  await page.navigate(viewerURL(fixture.full));
  await page.waitFor(`document.readyState === "complete"`);
  await sleep(300);
  await page.shot("chrome-01-lock");
  await page.call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }] });
  await sleep(200);
  await page.shot("chrome-01-lock-light");
  await page.call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "dark" }] });
  check("lock screen shows a password field", await page.eval(`!document.getElementById("lock").hidden && document.getElementById("app").hidden && document.activeElement === document.getElementById("password")`));
  check("viewer title stays neutral", await page.eval(`document.title`) === "Telegram Export");

  await page.click(["#password"]);
  await page.type("Wrong-pass9");
  const started = Date.now();
  await page.click(["#open"]);
  const wrongMessage = await page.waitFor(`document.getElementById("error").textContent`, 20000);
  check("wrong password is rejected with a message", /Wrong password/.test(wrongMessage || ""), wrongMessage);
  check("wrong password keeps the export locked", await page.eval(`document.getElementById("app").hidden`));
  console.log("  info key derivation + index check took " + (Date.now() - started) + " ms");
  await sleep(400);
  await page.shot("chrome-02-wrong-password");

  await page.eval(`document.getElementById("password").value = ""`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  const opened = await page.waitFor(`!document.getElementById("app").hidden && !!document.querySelector("iframe.view") && !!${frameDoc}.querySelector(".page_wrap") && ${frameDoc}.readyState === "complete"`, 20000);
  check("right password opens the export", !!opened);
  await page.waitFor(`Array.prototype.every.call(${frameDoc}.querySelectorAll("img"), function (img) { return img.complete && img.naturalWidth > 0; })`, 10000);
  await sleep(300);
  await page.shot("chrome-03-index");
  check("entry page is export_results.html", await page.eval(`document.getElementById("title").textContent`) === "Telegram Data Export", await page.eval(`document.getElementById("title").textContent`));
  const styled = await page.eval(`(function () { var doc = ${frameDoc}; var header = doc.querySelector(".page_header"); var s = doc.defaultView.getComputedStyle(doc.body); return { sheets: doc.styleSheets.length, font: s.fontFamily, margin: s.margin, header: header ? doc.defaultView.getComputedStyle(header).position : null }; })()`);
  check("entry page is styled by the export's stylesheet", styled.sheets >= 1 && styled.margin === "0px" && /apple-system|Helvetica|sans/i.test(styled.font), styled);
  check("entry avatar image decrypted to a blob", await page.eval(`(function () { var img = ${frameDoc}.querySelector("img.userpic"); return !!img && img.src.indexOf("blob:") === 0 && img.naturalWidth === 320; })()`));
  check("history title still neutral after unlock", await page.eval(`document.title`) === "Telegram Export");
  check("page address holds no file names", await page.eval(`/^#\\/p\\/[0-9a-f]{16}$/.test(location.hash)`), await page.eval(`location.hash`));

  await page.click(["iframe.view", "a[href='chats.html']"]);
  const chats = await page.waitFor(`!!${frameDoc}.querySelector(".chats_layout") && !!${frameDoc}.getElementById("chat_frame").contentDocument.querySelector(".history")`, 20000);
  check("chats pane opens with the first chat inside", !!chats);
  await page.waitFor(`(function () { var imgs = ${chatDoc}.querySelectorAll("img.photo"); return imgs.length > 0 && Array.prototype.every.call(imgs, function (img) { return img.src.indexOf("blob:") === 0; }); })()`, 15000);
  await sleep(500);
  await page.shot("chrome-04-chats");
  check("chat page scrolled to the latest message", await page.eval(`(function () { var d = ${chatDoc}; var h = d.documentElement; return h.scrollTop > 0; })()`));
  check("chat frame stays a srcdoc document", await page.eval(`${frameDoc}.getElementById("chat_frame").contentWindow.location.href`) === "about:srcdoc");
  const historyAfterChats = await page.eval(`history.length`);

  await page.click(["iframe.view", "#chat_frame", "a.photo_wrap"]);
  const lightbox = await page.waitFor(`(function () { var img = ${chatDoc}.querySelector(".lightbox.shown img.lightbox_media"); return !!img && img.src.indexOf("blob:") === 0 && img.complete && img.naturalWidth > 0 ? img.naturalWidth : 0; })()`, 15000);
  check("photo opens decrypted in the lightbox", lightbox === 640, lightbox);
  await sleep(300);
  await page.shot("chrome-05-lightbox-photo");
  await page.eval(`${chatDoc}.querySelector(".lightbox_next").click()`);
  const second = await page.waitFor(`(function () { var img = ${chatDoc}.querySelector(".lightbox.shown img.lightbox_media"); return !!img && img.complete && img.naturalWidth > 0 ? img.naturalWidth : 0; })()`, 15000);
  check("lightbox next item decrypts too", second === 420, second);
  await page.eval(`${chatDoc}.querySelector(".lightbox_close").click()`);

  await page.click(["iframe.view", "#chat_frame", "a.video_file_wrap"]);
  const video = await page.waitFor(`(function () { var v = ${chatDoc}.querySelector(".lightbox.shown video.lightbox_media"); return !!v && v.src.indexOf("blob:") === 0 && v.readyState >= 2 && v.duration > 1 ? { duration: v.duration, width: v.videoWidth } : null; })()`, 15000);
  check("video loads in the lightbox", !!video && video.width === 320, video);
  const playing = await page.waitFor(`(function () { var v = ${chatDoc}.querySelector(".lightbox.shown video.lightbox_media"); return !!v && v.currentTime > 0.2; })()`, 8000);
  check("video plays", !!playing);
  await page.shot("chrome-06-lightbox-video");
  await page.eval(`${chatDoc}.querySelector(".lightbox_close").click()`);

  const historyBeforeNested = await page.eval(`history.length`);
  await page.click(["iframe.view", "#chat_frame", ".pagination a"]);
  const nextPage = await page.waitFor(`!!${chatDoc}.querySelector("a.media_file")`, 15000);
  check("pagination inside the chat pane opens the next page there", !!nextPage && await page.eval(`!!${frameDoc}.querySelector(".chats_layout")`));
  check("nested page change adds no top-level history", await page.eval(`history.length`) === historyBeforeNested, [historyBeforeNested, await page.eval(`history.length`)]);
  await page.waitFor(`(function () { var img = ${chatDoc}.querySelector("img.sticker"); return !!img && img.complete && img.naturalWidth === 256; })()`, 10000);
  await page.shot("chrome-06b-chat-page-two");
  const pdfName = "Quarterly Report Q3 — финал.pdf";
  await page.click(["iframe.view", "#chat_frame", "a.media_file"]);
  const pdf = await waitForDownload(pdfName);
  const pdfExpected = fs.readFileSync(path.join(fixture.plainFull, "chats/0000_Alice Cooper/files", pdfName));
  check("file link downloads with its original name and content", !!pdf && pdf.equals(pdfExpected), pdf ? pdf.length : null);

  await page.eval(`${chatDoc}.querySelector(".pagination a").click()`);
  await page.waitFor(`!!${chatDoc}.querySelector(".reply_to a") && !!${chatDoc}.querySelector("a.photo_wrap")`, 15000);
  await page.click(["iframe.view", "#chat_frame", ".reply_to a"]);
  await sleep(600);
  check("in-page reply link stays inside the chat", await page.eval(`${frameDoc}.getElementById("chat_frame").contentWindow.location.href.indexOf("about:srcdoc") === 0 && !!${chatDoc}.querySelector(".history")`));

  await page.click(["iframe.view", ".dialog:nth-child(2)"]);
  const group = await page.waitFor(`(function () { var d = ${chatDoc}; var n = d.querySelector(".chat_header .name"); return n && /Привет/.test(n.textContent) ? n.textContent : ""; })()`, 15000);
  check("second chat opens in the chat pane", /Привет/.test(group || ""), group);
  check("switching chats adds no top-level history", await page.eval(`history.length`) === historyAfterChats, [historyAfterChats, await page.eval(`history.length`)]);
  await page.shot("chrome-07-second-chat");

  await page.click(["iframe.view", "a.back_link"]);
  await page.waitFor(`document.getElementById("title").textContent === "Telegram Data Export" && !!${frameDoc}.querySelector(".page_wrap")`, 15000);
  check("back link navigates to the entry page", await page.eval(`document.getElementById("title").textContent`) === "Telegram Data Export");
  await page.eval(`history.back()`);
  const backToChats = await page.waitFor(`!!document.querySelector("iframe.view") && !!${frameDoc}.querySelector(".chats_layout")`, 15000);
  check("browser back returns to the chats pane", !!backToChats);
  await page.eval(`history.back()`);
  const backToIndex = await page.waitFor(`!!document.querySelector("iframe.view") && !!${frameDoc}.querySelector(".page_wrap") && document.getElementById("title").textContent === "Telegram Data Export"`, 15000);
  check("browser back again returns to the entry page", !!backToIndex);
  await page.eval(`history.forward()`);
  const forward = await page.waitFor(`!!document.querySelector("iframe.view") && !!${frameDoc}.querySelector(".chats_layout")`, 15000);
  check("browser forward works", !!forward);

  await page.click(["iframe.view", "a[href='stories.html']"]).catch(async () => {
    await page.eval(`history.back()`);
    await page.waitFor(`!!${frameDoc}.querySelector("a[href='stories.html']")`, 10000);
    await page.click(["iframe.view", "a[href='stories.html']"]);
  });
  const stories = await page.waitFor(`(function () { var imgs = ${frameDoc}.querySelectorAll("img.story_thumb"); return imgs.length === 2 && Array.prototype.every.call(imgs, function (i) { return i.complete && i.naturalWidth > 0; }); })()`, 15000);
  check("story grid thumbnails decrypt", !!stories);
  await page.shot("chrome-08-stories");

  await page.click(["#files-button"]);
  const files = await page.waitFor(`!document.getElementById("files").hidden && document.querySelectorAll("#list .row").length`, 10000);
  const plainCount = countFiles(fixture.plainFull);
  check("All Files lists every file", files === plainCount, [files, plainCount]);
  check("All Files shows original paths", await page.eval(`Array.prototype.some.call(document.querySelectorAll("#list .name"), function (n) { return n.title === "chats/0001_Привет 🌍 Group/messages.html"; })`));
  await page.shot("chrome-09-all-files");
  await page.click(["#filter"]);
  await page.type("big_arch");
  const filtered = await page.waitFor(`document.querySelectorAll("#list .row").length === 1`, 5000);
  check("filter narrows the list", !!filtered);
  await page.click(["#list .row button:last-child"]);
  const big = await waitForDownload("big_archive.bin", 60000);
  const bigExpected = fs.readFileSync(path.join(fixture.plainFull, "chats/0000_Alice Cooper/files/big_archive.bin"));
  check("multi-chunk file downloads intact", !!big && big.equals(bigExpected), big ? big.length : null);
  await page.shot("chrome-10-filtered");

  await page.click(["#lock-button"]);
  const relocked = await page.waitFor(`document.readyState === "complete" && !document.getElementById("lock").hidden && document.getElementById("app").hidden`, 10000);
  check("Lock returns to the password screen", !!relocked);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  const restored = await page.waitFor(`!document.getElementById("app").hidden && document.getElementById("title").textContent === "All Files"`, 20000);
  check("unlocking again restores the current view", !!restored);
}

function countFiles(root) {
  let count = 0;
  for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
    if (entry.isDirectory()) {
      count += countFiles(path.join(root, entry.name));
    } else if (entry.isFile()) {
      count += 1;
    }
  }
  return count;
}

async function chatExportScenario() {
  console.log("chat export");
  const page = await openPage();
  check("chat export unlocks", !!(await unlock(page, fixture.chat)));
  await page.waitFor(`document.getElementById("title").textContent === "Alice Cooper"`, 10000);
  await sleep(500);
  await page.shot("chrome-11-chat-export");
  check("chat export opens messages.html", await page.eval(`document.getElementById("title").textContent`) === "Alice Cooper");
  const firstHash = await page.eval(`location.hash`);
  await page.click(["iframe.view", ".pagination a"]);
  await page.waitFor(`location.hash !== ${JSON.stringify(firstHash)} && !!${frameDoc}.querySelector(".history")`, 15000);
  const secondHash = await page.eval(`location.hash`);
  check("pagination link opens the next page in the viewer", secondHash !== firstHash && /^#\/p\/[0-9a-f]{16}$/.test(secondHash), [firstHash, secondHash]);
  await page.eval(`history.back()`);
  const returned = await page.waitFor(`location.hash === ${JSON.stringify(firstHash)} && !!${frameDoc}.querySelector(".history")`, 15000);
  check("back returns to the first page", !!returned);
  check("toolbar back button enabled after navigating", await page.eval(`(history.forward(), true)`) && !!(await page.waitFor(`location.hash === ${JSON.stringify(secondHash)} && !document.getElementById("back").disabled`, 10000)));
  await page.click(["#back"]);
  check("toolbar back button goes back", !!(await page.waitFor(`location.hash === ${JSON.stringify(firstHash)} && !!${frameDoc}.querySelector("a.media_voice_message")`, 10000)));
  await page.click(["iframe.view", "a.media_voice_message"]);
  const voice = await waitForDownload("audio_5.ogg");
  check("voice message downloads with its name", !!voice && voice.equals(fs.readFileSync(path.join(fixture.plainChat, "voice_messages/audio_5.ogg"))));
}

async function jsonExportScenario() {
  console.log("json export");
  const page = await openPage();
  await page.navigate(viewerURL(fixture.json));
  await page.waitFor(`!!document.getElementById("password")`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  const list = await page.waitFor(`!document.getElementById("app").hidden && !document.getElementById("files").hidden && document.querySelectorAll("#list .row").length`, 20000);
  check("export without HTML pages opens the file list", list === 2, list);
  await page.shot("chrome-12-json-export");
  await page.click(["#list .row:last-child button:last-child"]);
  const json = await waitForDownload("result.json");
  check("result.json downloads intact", !!json && json.equals(fs.readFileSync(path.join(fixture.plainJson, "result.json"))));
}

function copyTree(source, target) {
  fs.cpSync(source, target, { recursive: true });
  return target;
}

async function tamperScenario() {
  console.log("tampering");
  const base = path.join(work, "tamper");
  const page = await openPage();

  const indexBroken = copyTree(fixture.chat, path.join(base, "index"));
  const html = fs.readFileSync(path.join(indexBroken, "Telegram Export.html"), "utf8");
  const config = JSON.parse(/<script type="application\/json" id="tgx-config">([^<]*)<\/script>/.exec(html)[1]);
  const indexFile = path.join(indexBroken, "data", config.index.id.slice(0, 2), config.index.id + ".0.js");
  const indexText = fs.readFileSync(indexFile, "utf8");
  const at = indexText.length - 20;
  fs.writeFileSync(indexFile, indexText.slice(0, at) + (indexText[at] === "A" ? "B" : "A") + indexText.slice(at + 1));
  await page.navigate(viewerURL(indexBroken));
  await page.waitFor(`!!document.getElementById("password")`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  const damaged = await page.waitFor(`document.getElementById("error").textContent`, 20000);
  check("tampered index with the right password reports damage, not a wrong password", /damaged/.test(damaged || "") && !/Wrong/.test(damaged || ""), damaged);

  const missing = copyTree(fixture.chat, path.join(base, "missing"));
  fs.rmSync(path.join(missing, "data"), { recursive: true });
  await page.navigate(viewerURL(missing));
  await page.waitFor(`!!document.getElementById("password")`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  const missingText = await page.waitFor(`document.getElementById("error").textContent`, 20000);
  check("missing data folder is explained", /missing/.test(missingText || ""), missingText);
  await page.shot("chrome-13-missing-data");

  const swapped = copyTree(fixture.chat, path.join(base, "swapped"));
  const bigChunks = findChunks(swapped, 3);
  fs.copyFileSync(bigChunks[0], bigChunks[1] + ".tmp");
  fs.copyFileSync(bigChunks[1], bigChunks[0]);
  fs.renameSync(bigChunks[1] + ".tmp", bigChunks[1]);
  check("swapped chunks are rejected", !(await downloadInViewer(page, swapped, "big_archive.bin")));
  const truncated = copyTree(fixture.chat, path.join(base, "truncated"));
  fs.rmSync(findChunks(truncated, 3)[2]);
  check("a file with a missing last chunk is rejected", !(await downloadInViewer(page, truncated, "big_archive.bin")));
  const flipped = copyTree(fixture.chat, path.join(base, "flipped"));
  const chunk = findChunks(flipped, 3)[1];
  const text = fs.readFileSync(chunk, "utf8");
  const middle = Math.floor(text.length / 2);
  fs.writeFileSync(chunk, text.slice(0, middle) + (text[middle] === "Q" ? "R" : "Q") + text.slice(middle + 1));
  check("a modified chunk is rejected", !(await downloadInViewer(page, flipped, "big_archive.bin")));
  await page.shot("chrome-14-damaged-download");
}

function findChunks(folder, count) {
  const data = path.join(folder, "data");
  const byId = new Map();
  for (const shard of fs.readdirSync(data)) {
    for (const name of fs.readdirSync(path.join(data, shard))) {
      const match = /^([0-9a-f]{16})\.(\d+)\.js$/.exec(name);
      if (match) {
        const list = byId.get(match[1]) || [];
        list[Number(match[2])] = path.join(data, shard, name);
        byId.set(match[1], list);
      }
    }
  }
  for (const list of byId.values()) {
    if (list.length === count && list.every(Boolean)) {
      return list;
    }
  }
  throw new Error("no file with " + count + " chunks");
}

async function downloadInViewer(page, folder, name) {
  for (const [guid, entry] of downloadEvents) {
    if (entry.name === name) {
      downloadEvents.delete(guid);
    }
  }
  try {
    fs.rmSync(path.join(downloads, name));
  } catch (error) {}
  await page.navigate(viewerURL(folder) + "#/files");
  await page.waitFor(`!!document.getElementById("password")`);
  await page.click(["#password"]);
  await page.type(password);
  await page.click(["#open"]);
  await page.waitFor(`!document.getElementById("files").hidden && document.querySelectorAll("#list .row").length > 0`, 20000);
  await page.click(["#filter"]);
  await page.type(name);
  await page.waitFor(`document.querySelectorAll("#list .row").length === 1`, 5000);
  await page.click(["#list .row button:last-child"]);
  const toast = await page.waitFor(`document.getElementById("toast").classList.contains("shown") && document.getElementById("toast").textContent`, 15000);
  const data = await waitForDownload(name, 1500);
  return !!data || !toast;
}

async function plainExportScenario() {
  console.log("plain export (unencrypted, opened directly)");
  const page = await openPage();
  await page.navigate(pathToFileURL(path.join(fixture.plainFull, "chats/0000_Alice Cooper/messages.html")).href);
  check("plain chat page loads", !!(await page.waitFor(`document.readyState === "complete" && !!document.querySelector(".history")`, 15000)));
  await page.click(["a.photo_wrap"]);
  const photo = await page.waitFor(`(function () { var img = document.querySelector(".lightbox.shown img.lightbox_media"); return !!img && img.complete && img.naturalWidth > 0 ? img.naturalWidth : 0; })()`, 10000);
  check("plain export lightbox still shows the photo", photo === 640, photo);
  await page.shot("chrome-15-plain-export");
  await page.eval(`document.querySelector(".lightbox_close").click()`);
  await page.click([".reply_to a"]);
  check("plain export reply link still sets the message hash", !!(await page.waitFor(`location.hash === "#go_to_message2"`, 5000)));
  await page.navigate(pathToFileURL(path.join(fixture.plainFull, "chats.html")).href);
  await page.waitFor(`document.readyState === "complete"`, 10000);
  await page.click([".dialog:nth-child(2)"]);
  check("plain chats pane still switches chats", !!(await page.waitFor(`decodeURIComponent(document.getElementById("chat_frame").src).indexOf("0001_") >= 0`, 10000)));
}

try {
  await plainExportScenario();
  await fullExportScenario();
  await chatExportScenario();
  await jsonExportScenario();
  await tamperScenario();
} catch (error) {
  failures.push("exception: " + error.message);
  console.log("  FAIL exception: " + error.stack);
} finally {
  const unexpected = consoleErrors.filter((text) => !/Failed to load resource|ERR_FILE_NOT_FOUND|net::ERR/.test(text));
  check("no script errors in the console", unexpected.length === 0, unexpected.slice(0, 5));
  try {
    await cdp.send("Browser.close");
  } catch (error) {}
  chrome.kill();
  await new Promise((resolve) => {
    if (chrome.exitCode !== null) {
      resolve();
    } else {
      chrome.once("exit", resolve);
      setTimeout(resolve, 5000);
    }
  });
  fs.rmSync(work, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
}
console.log(`chrome: ${passed} passed, ${failures.length} failed`);
process.exit(failures.length ? 1 : 0);
