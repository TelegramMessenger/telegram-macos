import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [fixtureJson, password, shots, firefox] = process.argv.slice(2);
if (!fixtureJson || !password || !shots || !firefox) {
  console.error("usage: node firefox.mjs <fixture.json> <password> <screenshot dir> <firefox binary>");
  process.exit(2);
}
const fixture = JSON.parse(fs.readFileSync(fixtureJson, "utf8"));
fs.mkdirSync(shots, { recursive: true });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), "tgx-firefox-"));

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

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const browser = spawn(firefox, ["--headless", "--remote-debugging-port=0", "--profile", profile, "--no-remote", "about:blank"], { stdio: ["ignore", "pipe", "pipe"] });
const endpoint = await new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error("Firefox did not start")), 30000);
  const listen = (data) => {
    const match = /WebDriver BiDi listening on (ws:\/\/\S+)/.exec(String(data));
    if (match) {
      clearTimeout(timer);
      resolve(match[1]);
    }
  };
  browser.stdout.on("data", listen);
  browser.stderr.on("data", listen);
});

const socket = new WebSocket(endpoint + "/session");
await new Promise((resolve, reject) => {
  socket.onopen = resolve;
  socket.onerror = reject;
});
let seed = 0;
const pending = new Map();
const consoleErrors = [];
socket.onmessage = (event) => {
  const message = JSON.parse(event.data);
  if (message.id && pending.has(message.id)) {
    const { resolve, reject } = pending.get(message.id);
    pending.delete(message.id);
    if (message.type === "error") {
      reject(new Error(message.error + ": " + message.message));
    } else {
      resolve(message.result);
    }
  } else if (message.method === "log.entryAdded" && message.params.level === "error") {
    consoleErrors.push(message.params.text);
  }
};
function send(method, params = {}) {
  const id = ++seed;
  socket.send(JSON.stringify({ id, method, params }));
  return new Promise((resolve, reject) => pending.set(id, { resolve, reject }));
}

let status = 1;
try {
  await send("session.new", { capabilities: {} });
  await send("session.subscribe", { events: ["log.entryAdded"] });
  const { contexts } = await send("browsingContext.getTree", {});
  const context = contexts[0].context;
  await send("browsingContext.setViewport", { context, viewport: { width: 1280, height: 860 } });

  const evaluate = async (expression) => {
    const result = await send("script.evaluate", { expression: `(async function () { return JSON.stringify(await (${expression})); })()`, target: { context }, awaitPromise: true, resultOwnership: "none" });
    if (result.type === "exception") {
      throw new Error(expression + ": " + (result.exceptionDetails && result.exceptionDetails.text));
    }
    const value = result.result && result.result.value;
    return value === undefined ? undefined : JSON.parse(value);
  };
  const waitFor = async (expression, timeout = 20000) => {
    const end = Date.now() + timeout;
    let last;
    while (Date.now() < end) {
      try {
        last = await evaluate(expression);
        if (last) {
          return last;
        }
      } catch (error) {
        last = String(error);
      }
      await sleep(150);
    }
    return false;
  };
  const shot = async (name) => {
    const { data } = await send("browsingContext.captureScreenshot", { context });
    fs.writeFileSync(path.join(shots, name + ".png"), Buffer.from(data, "base64"));
  };
  const viewerURL = (folder) => pathToFileURL(path.join(folder, "Telegram Export.html")).href;
  const submit = (value) => evaluate(`(function () { var field = document.getElementById("password"); field.value = ${JSON.stringify(value)}; field.dispatchEvent(new Event("input", { bubbles: true })); document.getElementById("open").click(); return true; })()`);
  const frameDoc = `document.querySelector("iframe.view").contentDocument`;
  const chatDoc = `${frameDoc}.getElementById("chat_frame").contentDocument`;

  console.log("firefox full export (" + path.basename(fixture.full) + ")");
  await send("browsingContext.navigate", { context, url: viewerURL(fixture.full), wait: "complete" });
  await waitFor(`!!document.getElementById("password")`);
  await sleep(300);
  await shot("firefox-01-lock");
  check("lock screen shows a password field", await evaluate(`!document.getElementById("lock").hidden && document.getElementById("app").hidden`));
  check("Web Crypto is available on file://", await evaluate(`!!(window.crypto && window.crypto.subtle)`));

  await submit("Wrong-pass9");
  const wrong = await waitFor(`document.getElementById("error").textContent`);
  check("wrong password is rejected with a message", /Wrong password/.test(wrong || ""), wrong);
  check("wrong password keeps the export locked", await evaluate(`document.getElementById("app").hidden`));
  await shot("firefox-02-wrong-password");

  const started = Date.now();
  await submit(password);
  const opened = await waitFor(`!document.getElementById("app").hidden && !!document.querySelector("iframe.view") && !!${frameDoc} && !!${frameDoc}.querySelector(".page_wrap") && ${frameDoc}.readyState === "complete"`, 30000);
  check("right password opens the export", !!opened);
  console.log("  info unlock took " + (Date.now() - started) + " ms");
  await waitFor(`Array.prototype.every.call(${frameDoc}.querySelectorAll("img"), function (img) { return img.complete && img.naturalWidth > 0; })`, 10000);
  await sleep(300);
  await shot("firefox-03-index");
  check("entry avatar image decrypted to a blob", await evaluate(`(function () { var img = ${frameDoc}.querySelector("img.userpic"); return !!img && img.src.indexOf("blob:") === 0 && img.naturalWidth === 320; })()`));

  await evaluate(`(function () { ${frameDoc}.querySelector("a[href='chats.html']").click(); return true; })()`);
  const chats = await waitFor(`!!${frameDoc}.querySelector(".chats_layout") && !!${chatDoc} && !!${chatDoc}.querySelector(".history")`, 20000);
  check("chats pane opens with the first chat inside", !!chats);
  const photos = await waitFor(`(function () { var imgs = ${chatDoc}.querySelectorAll("img.photo"); return imgs.length > 0 && Array.prototype.every.call(imgs, function (img) { return img.src.indexOf("blob:") === 0 && img.complete && img.naturalWidth > 0; }); })()`, 15000);
  check("chat photos decrypt", !!photos);
  await sleep(400);
  await shot("firefox-04-chats");

  await evaluate(`(function () { ${chatDoc}.querySelector("a.photo_wrap").click(); return true; })()`);
  const lightbox = await waitFor(`(function () { var img = ${chatDoc}.querySelector(".lightbox.shown img.lightbox_media"); return !!img && img.src.indexOf("blob:") === 0 && img.complete && img.naturalWidth > 0 ? img.naturalWidth : 0; })()`, 15000);
  check("photo opens decrypted in the lightbox", lightbox === 640, lightbox);
  await sleep(300);
  await shot("firefox-05-lightbox-photo");
  await evaluate(`(function () { ${chatDoc}.querySelector(".lightbox_close").click(); return true; })()`);

  await evaluate(`(function () { ${chatDoc}.querySelector("a.video_file_wrap").click(); return true; })()`);
  const video = await waitFor(`(function () { var v = ${chatDoc}.querySelector(".lightbox.shown video.lightbox_media"); return !!v && v.src.indexOf("blob:") === 0 && v.readyState >= 1 && v.duration > 1 ? { duration: v.duration, width: v.videoWidth } : null; })()`, 15000);
  check("video loads in the lightbox", !!video && video.width === 320, video);
  await shot("firefox-06-lightbox-video");

  check("page address holds no file names", await evaluate(`/^#\\/p\\/[0-9a-f]{16}$/.test(location.hash) || /^#\\/p\\/[0-9a-f]{16}/.test(location.hash)`), await evaluate(`location.hash`));
  check("no script errors", consoleErrors.length === 0, consoleErrors.slice(0, 3));
  status = failures.length === 0 ? 0 : 1;
} catch (error) {
  console.log("  FAIL " + String(error));
  failures.push(String(error));
} finally {
  try {
    socket.close();
  } catch (error) {
  }
  browser.kill("SIGKILL");
  await sleep(300);
  fs.rmSync(profile, { recursive: true, force: true });
}
console.log("firefox: " + passed + " passed, " + failures.length + " failed");
process.exit(status);
