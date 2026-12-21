const api = globalThis.browser ?? chrome;
const tabs = new Map();
let socket;
let reconnect;
let heartbeat;
let status = "unpaired";

function browserName() {
  if (api.runtime.getURL("").startsWith("safari-web-extension:")) return "safari";
  if (navigator.userAgent.includes("Edg/")) return "edge";
  if (navigator.brave) return "brave";
  return navigator.userAgent.includes("Chrome/") ? "chrome" : "other";
}

function publish() {
  if (status !== "ready") return;
  const rows = Array.from(tabs, ([id, tab]) => ({
    id, title: tab.title, playing: [...tab.frames.values()].some(Boolean)
  }));
  socket.send(JSON.stringify({ type: "tabs", tabs: rows }));
}

function setLevel(tab, level) {
  tab.level = level;
  for (const frame of tab.frames.keys()) {
    try {
      frame.postMessage({ level });
    } catch (error) {
      console.warn("VolumeByApp: frame disconnected", error);
      tab.frames.delete(frame);
    }
  }
  if (level === 100 && !tab.frames.size) {
    tabs.delete(tab.id);
    publish();
  }
}

function reset() {
  for (const tab of tabs.values()) setLevel(tab, 100);
}

api.runtime.onConnect.addListener(port => {
  const sender = port.sender?.tab;
  if (port.name !== "media" || !Number.isInteger(sender?.id)) return;
  const id = sender.id;
  const tab = tabs.get(id) ?? { id, level: 100, frames: new Map() };
  tab.title = sender.title?.slice(0, 160) || api.i18n.getMessage("mediaTab", String(id));
  tabs.set(id, tab);
  tab.frames.set(port, false);
  port.postMessage({ level: tab.level });
  port.onMessage.addListener(({ playing }) => {
    tab.frames.set(port, playing === true);
    publish();
  });
  port.onDisconnect.addListener(() => {
    tab.frames.delete(port);
    // Keep an adjusted tab through navigation and media-player replacement.
    if (!tab.frames.size && tab.level === 100 && tabs.get(id) === tab) tabs.delete(id);
    publish();
  });
});

api.tabs.onRemoved.addListener(id => {
  if (tabs.delete(id)) publish();
});

api.tabs.onUpdated.addListener((id, change) => {
  const tab = tabs.get(id);
  if (tab?.frames.size && change.title) {
    tab.title = change.title.slice(0, 160);
    publish();
  }
});

function disconnect(reason) {
  clearTimeout(reconnect);
  clearInterval(heartbeat);
  const previous = socket;
  socket = undefined;
  previous?.close();
  status = reason;
  reset();
}

async function connect() {
  const { pairing } = await api.storage.local.get("pairing");
  if (!pairing || socket) return;
  status = "connecting";
  const ws = new WebSocket("ws://127.0.0.1:47631");
  socket = ws;
  const nonce = crypto.randomUUID();
  const encoder = new TextEncoder();
  let lastMessage = Date.now();
  const send = value => ws.send(JSON.stringify(value));
  ws.onopen = () => send({ type: "hello", nonce });
  ws.onclose = () => {
    if (socket !== ws) return;
    disconnect("offline");
    reconnect = setTimeout(connect, 5000);
  };
  heartbeat = setInterval(() => {
    if (Date.now() - lastMessage > 45000 || status !== "ready") ws.close();
    else send({ type: "ping" });
  }, 20000);
  ws.onmessage = async event => {
    if (socket !== ws) return;
    try {
      const message = JSON.parse(event.data);
      lastMessage = Date.now();
      if (status === "connecting" && message.type === "proof") {
        const key = await crypto.subtle.importKey("raw", encoder.encode(pairing),
          { name: "HMAC", hash: "SHA-256" }, false, ["verify", "sign"]);
        const valid = await crypto.subtle.verify("HMAC", key,
          Uint8Array.from(atob(message.proof), c => c.charCodeAt(0)),
          encoder.encode(`app:${nonce}:${message.nonce}`));
        if (ws !== socket) return;
        if (!valid) { disconnect("invalid"); return; }
        const browser = browserName();
        const bytes = await crypto.subtle.sign("HMAC", key, encoder.encode(`extension:${message.nonce}:${browser}`));
        if (ws !== socket) return;
        status = "verified";
        send({ type: "auth", browser, proof: btoa(String.fromCharCode(...new Uint8Array(bytes))) });
      } else if (status === "verified" && message.type === "ready") {
        status = "ready";
        publish();
      } else if (status === "ready") {
        if (message.type === "reset") reset();
        if (message.type === "level" && tabs.has(message.id) && Number.isInteger(message.level)
            && message.level >= 0 && message.level <= 100) {
          setLevel(tabs.get(message.id), message.level);
        }
      }
    } catch (error) {
      console.error("VolumeByApp: failed to process connection message", error);
      ws.close();
    }
  };
}

api.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url !== api.runtime.getURL("popup.html")) return;
  if (message.type === "status") {
    reply({ status, count: tabs.size });
    return;
  }
  if (message.type !== "pair" && message.type !== "forget") return;
  const code = message.type === "pair" ? message.code : "";
  api.storage.local.set({ pairing: code }).then(() => {
    disconnect("unpaired");
    return connect();
  }).then(() => reply({ status }), error => reply({ error: error.message }));
  return true;
});

connect().catch(error => console.error("VolumeByApp: connection failed", error));
