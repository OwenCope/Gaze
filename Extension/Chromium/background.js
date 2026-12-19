// Gaze Autofill: carries a request from a page's Gaze button to Gaze, and the answer back.
//
// The website is never taken from the page. It is the origin the browser itself reports for
// the frame that asked (sender.origin), so a page cannot ask for another site's password.

const HOST = "com.gazeunlock.autofill";
const OPERATIONS = new Set(["status", "fill", "code", "save"]);

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  const origin = sender.origin;
  if (!sender.tab || typeof origin !== "string" || !origin.startsWith("https://")) {
    sendResponse({ ok: false, error: "Gaze fills only on secure (https) websites." });
    return false;
  }
  if (!message || !OPERATIONS.has(message.operation)) {
    sendResponse({ ok: false, error: "That request isn't one Gaze answers." });
    return false;
  }
  const request = {
    version: 1,
    operation: message.operation,
    requestID: crypto.randomUUID().toUpperCase(),
    origin,
  };
  if (message.operation === "save") {
    request.username = String(message.username || "").slice(0, 4096);
    request.password = String(message.password || "").slice(0, 16384);
    if (!request.password) {
      sendResponse({ ok: false });
      return false;
    }
  }
  chrome.runtime.sendNativeMessage(HOST, request, (response) => {
    if (chrome.runtime.lastError || !response) {
      sendResponse({ ok: false, error: "Gaze isn't reachable. Open Gaze and turn on Autofill in Settings." });
      return;
    }
    if (response.requestID !== request.requestID) {
      sendResponse({ ok: false, error: "Gaze's answer didn't match. Nothing was filled." });
      return;
    }
    sendResponse(response);
  });
  return true;
});
