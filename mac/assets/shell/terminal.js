const terminalContainer = document.getElementById("terminal");
const terminal = new Terminal({
  fontFamily: '"Ubuntu Mono", Menlo, Monaco, monospace',
  fontSize: 15,
  scrollback: 5000,
  cursorBlink: true,
  allowProposedApi: true,
  theme: { background: "#18181b", foreground: "#f4f4f5" }
});
const fit = new FitAddon.FitAddon();
const send = (type, data = {}) => {
  if (window.OsmiumShell && typeof window.OsmiumShell.postMessage === "function") {
    window.OsmiumShell.postMessage(JSON.stringify({ type, ...data }));
  }
};

terminal.loadAddon(fit);
terminal.open(terminalContainer);
terminal.parser.registerOscHandler(52, () => true);

terminal.onData(text => {
  for (let offset = 0; offset < text.length;) {
    let end = Math.min(offset + 4096, text.length);
    if (end < text.length && /[\uD800-\uDBFF]/.test(text[end - 1])) end--;
    send("input", { text: text.slice(offset, end) });
    offset = end;
  }
});

terminal.onBinary(text => send("binary", { text: btoa(text) }));
terminal.onResize(({ cols, rows }) => send("resize", { cols, rows }));

terminal.attachCustomKeyEventHandler(event => {
  const key = event.key.toLowerCase();
  if (event.type !== "keydown") return true;
  if ((event.metaKey && !event.ctrlKey && !event.altKey && key === "c") ||
      (event.ctrlKey && event.shiftKey && key === "c") ||
      (event.ctrlKey && key === "insert")) {
    if (terminal.hasSelection()) {
      send("copy", { text: terminal.getSelection() });
      return false;
    }
    return !event.metaKey;
  }
  if ((event.metaKey && !event.ctrlKey && !event.altKey && key === "v") ||
      (event.ctrlKey && event.shiftKey && key === "v") ||
      (event.shiftKey && key === "insert")) {
    send("paste");
    return false;
  }
  return true;
});

window.__osmiumShellReceive = (data) => {
  if (!data || typeof data !== "object") return;
  if (data.type === "output") {
    const raw = atob(data.text);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    terminal.write(bytes, () => send("rendered", { sequence: data.sequence }));
  } else if (data.type === "paste") {
    terminal.paste(data.text);
  } else if (data.type === "localization") {
    document.documentElement.lang = data.language || "en";
    document.title = data.title || "";
    terminalContainer.setAttribute("aria-label", data.label || "");
  } else if (data.type === "stop") {
    terminal.options.disableStdin = true;
  } else if (data.type === "focus") {
    terminal.focus();
  }
};

new ResizeObserver(() => {
  try { fit.fit(); } catch (_) {}
}).observe(terminalContainer);

document.fonts.ready.then(() => {
  try { fit.fit(); } catch (_) {}
  terminal.focus();
  send("ready");
});
