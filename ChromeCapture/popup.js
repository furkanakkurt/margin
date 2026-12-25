import { CaptureError, checkURL, makePayload, withoutQuery } from "./capture.js";

const element = (id) => document.getElementById(id);
const form = element("form");
const fields = { title: element("title"), url: element("url"), selection: element("selection") };

function show(message, isError = false) {
  element("status").textContent = message;
  element("status").classList.toggle("error", isError);
}

// Runs inside the page. For text selected in a form field Chrome reports a collapsed selection, so it is never read.
function readSelection() {
  const selection = window.getSelection();
  return selection && !selection.isCollapsed ? selection.toString() : "";
}

async function selectedText(tabId) {
  const [frame] = await chrome.scripting.executeScript({ target: { tabId }, func: readSelection });
  return frame?.result ?? "";
}

function refreshButtons() {
  element("remove-query").disabled = withoutQuery(fields.url.value) === fields.url.value;
  element("remove-quote").disabled = fields.selection.value === "";
}

async function load() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || tab.incognito) throw new CaptureError("This page can't be captured.");
  checkURL(tab.url);

  fields.title.value = tab.title ?? "";
  fields.url.value = tab.url;
  try {
    fields.selection.value = await selectedText(tab.id);
    if (!fields.selection.value) {
      element("hint").textContent = "No text is selected. Text in PDFs and embedded frames can't be read.";
    }
  } catch {
    element("hint").textContent = "Chrome doesn't let extensions read this page. You can still copy its link.";
  }
  refreshButtons();
  form.hidden = false;
  element("copy").focus();
}

form.addEventListener("input", () => {
  refreshButtons();
  show("");
});

element("remove-query").addEventListener("click", () => {
  fields.url.value = withoutQuery(fields.url.value);
  refreshButtons();
});

element("remove-quote").addEventListener("click", () => {
  fields.selection.value = "";
  refreshButtons();
});

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  try {
    const payload = makePayload({
      title: fields.title.value, url: fields.url.value.trim(), selection: fields.selection.value,
    });
    await navigator.clipboard.writeText(payload);
    show("Copied. In Margin, choose Import Capture (⇧⌘V).");
  } catch (error) {
    show(error instanceof CaptureError ? error.message : "Chrome refused to write to the clipboard.", true);
  }
});

load().catch((error) => {
  show(error instanceof CaptureError ? error.message : "This page can't be captured.", true);
});
