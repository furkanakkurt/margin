// Loads the extension in a headless Chrome with a temporary profile and uses the real popup on synthetic pages.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const chromePath = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
if (!existsSync(chromePath)) throw new Error(`Chrome not found at ${chromePath}`);

const pages = {
  "/article": `<title>Çalışma [draft] 🌿</title><p id="quote">First line</p><p>Second line</p>
    <textarea id="secret">form value</textarea>`,
};
const server = createServer((request, response) => {
  const page = pages[new URL(request.url, "http://x").pathname];
  response.writeHead(page ? 200 : 404, { "content-type": "text/html; charset=utf-8" }).end(page);
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const site = `http://127.0.0.1:${server.address().port}`;

const profile = await mkdtemp(join(tmpdir(), "margin-chrome-"));
const chrome = spawn(chromePath, [
  "--headless=new", `--user-data-dir=${profile}`, "--remote-debugging-pipe", "--enable-unsafe-extension-debugging",
  "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-sync",
  "--use-mock-keychain", "about:blank",
], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });

let nextID = 1;
let buffer = "";
const waiting = new Map();
chrome.stdio[4].setEncoding("utf8").on("data", (chunk) => {
  buffer += chunk;
  const messages = buffer.split("\0");
  buffer = messages.pop();
  for (const message of messages.map((text) => JSON.parse(text))) {
    const { resolve, reject } = waiting.get(message.id) ?? {};
    waiting.delete(message.id);
    if (message.error) reject?.(new Error(message.error.message));
    else resolve?.(message.result);
  }
});

function send(method, params = {}, sessionId) {
  const id = nextID++;
  chrome.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
  return new Promise((resolve, reject) => {
    waiting.set(id, { resolve, reject });
    setTimeout(() => waiting.delete(id) && reject(new Error(`${method} timed out: ${params.expression ?? ""}`)), 30_000).unref();
  });
}

async function evaluate(session, expression) {
  const { result, exceptionDetails } = await send(
    "Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture: true }, session,
  );
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}

async function until(check, label) {
  for (const deadline = Date.now() + 30_000; Date.now() < deadline;) {
    const value = await check();
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error(`timed out: ${label}`);
}

const attach = async (targetId) => (await send("Target.attachToTarget", { targetId, flatten: true })).sessionId;

async function openPage(url, prepare) {
  const { targetId } = await send("Target.createTarget", { url });
  const session = await attach(targetId);
  await until(() => evaluate(session, "document.readyState === 'complete'"), url);
  if (prepare) await evaluate(session, prepare);
  return targetId;
}

async function openPopup(extension, page) {
  await send("Target.activateTarget", { targetId: page });
  const { targetInfos: tabs } = await send("Target.getTargets", { filter: [{ type: "tab" }] });
  const { url } = (await send("Target.getTargetInfo", { targetId: page })).targetInfo;
  const tab = tabs.findLast((info) => info.url === url);
  await send("Extensions.triggerAction", { id: extension, targetId: tab.targetId });
  const popup = await until(async () => {
    const { targetInfos } = await send("Target.getTargets");
    return targetInfos.find((info) => info.url === `chrome-extension://${extension}/popup.html`);
  }, "popup");
  const session = await attach(popup.targetId);
  await until(() => evaluate(session, `document.getElementById("form")?.hidden === false
    || Boolean(document.getElementById("status")?.textContent)`), "popup content");
  return {
    read: (id, property = "value") => evaluate(session, `document.getElementById(${JSON.stringify(id)}).${property}`),
    run: (script) => evaluate(session, script),
    close: () => send("Target.closeTarget", { targetId: popup.targetId }),
  };
}

const select = `getSelection().selectAllChildren(document.body); getSelection().setBaseAndExtent(
  document.getElementById("quote").firstChild, 0, document.getElementById("quote").nextElementSibling.firstChild, 11)`;
const checks = [];
async function check(name, body) {
  await body();
  checks.push(name);
  console.log(`ok - ${name}`);
}

try {
  const { id } = await send("Extensions.loadUnpacked", { path: fileURLToPath(new URL("..", import.meta.url)) });
  await send("Browser.grantPermissions", { origin: `chrome-extension://${id}`, permissions: ["clipboardReadWrite"] });

  await check("captures title, link and selection, and copies only on request", async () => {
    const popup = await openPopup(id, await openPage(`${site}/article?token=1#part`, select));
    assert.equal(await popup.read("title"), "Çalışma [draft] 🌿");
    assert.equal(await popup.read("url"), `${site}/article?token=1#part`);
    assert.match(await popup.read("selection"), /^First line\s+Second line$/);
    assert.equal(await popup.run("navigator.clipboard.readText()"), "");
    await popup.run("document.getElementById('remove-query').click(); document.getElementById('copy').click()");
    await until(async () => (await popup.read("status", "textContent")).startsWith("Copied"), "copy");
    const [prefix, json] = (await popup.run("navigator.clipboard.readText()")).split("\n");
    assert.equal(prefix, "MARGIN_CAPTURE_V1");
    assert.equal(JSON.parse(json).url, `${site}/article#part`);
    assert.match(JSON.parse(json).selection, /^First line\s+Second line$/);
    await popup.close();
  });

  await check("doesn't read text selected in a form field", async () => {
    const page = await openPage(`${site}/article?form`, "document.getElementById('secret').select()");
    const popup = await openPopup(id, page);
    assert.equal(await popup.read("selection"), "");
    assert.match(await popup.read("hint", "textContent"), /No text is selected/);
    await popup.close();
  });

  await check("reports oversized text and a refused clipboard", async () => {
    const popup = await openPopup(id, await openPage(`${site}/article?big`));
    await popup.run("document.getElementById('selection').value = 'x'.repeat(70000); document.getElementById('copy').click()");
    await until(async () => /over 64 KB/.test(await popup.read("status", "textContent")), "size message");
    await popup.run(`document.getElementById('selection').value = '';
      navigator.clipboard.writeText = () => Promise.reject(new Error('denied')); document.getElementById('copy').click()`);
    await until(async () => /refused/.test(await popup.read("status", "textContent")), "clipboard message");
    await popup.close();
  });

  await check("offers nothing on a restricted page", async () => {
    const popup = await openPopup(id, await openPage("chrome://version/"));
    assert.equal(await popup.read("form", "hidden"), true);
    assert.match(await popup.read("status", "textContent"), /can't be captured|Only http/);
    await popup.close();
  });
  console.log(`${checks.length} browser checks passed`);
} finally {
  chrome.kill();
  await new Promise((resolve) => (chrome.exitCode ?? chrome.signalCode) === null ? chrome.once("exit", resolve) : resolve());
  server.close();
  await rm(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
}
