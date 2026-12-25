// The clipboard format shared with Capture.swift. tests/capture.test.mjs checks both against the same fixtures.
export const PREFIX = "MARGIN_CAPTURE_V1";
export const MAX_BYTES = 64 * 1024;

export class CaptureError extends Error {}

export function byteLength(text) {
  return new TextEncoder().encode(text).length;
}

export function checkURL(url) {
  // The raw text decides, because new URL() repairs what Margin rejects, such as line breaks or "https:///path".
  const authority = /^https?:\/\/([^/?#\\]+)/i.exec(url)?.[1];
  if (!authority || /[\p{Cc}\s]/u.test(url) || !URL.canParse(url)) {
    throw new CaptureError("Only http and https pages can be captured.");
  }
  if (authority.includes("@")) throw new CaptureError("Remove the user name or password from the address.");
}

export function withoutQuery(url) {
  return url.replace(/\?[^#]*/, "");
}

export function makePayload(capture) {
  const isValid = Object.keys(capture).sort().join() === "selection,title,url"
    && Object.values(capture).every((value) => typeof value === "string");
  if (!isValid) throw new CaptureError("The capture is incomplete.");
  checkURL(capture.url);
  const { title, url, selection } = capture;
  const payload = `${PREFIX}\n${JSON.stringify({ title, url, selection })}`;
  if (byteLength(payload) > MAX_BYTES) throw new CaptureError("The capture is over 64 KB. Shorten the quote.");
  return payload;
}
