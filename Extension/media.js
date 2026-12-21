(() => {
  const api = globalThis.browser ?? chrome;
  const media = new Map();
  let level = 100;
  let port;
  let playing;
  let reconnect;

  // Only our own attenuation is reversible. Keep the player's latest independent setting.
  function apply(element, state) {
    if (element.volume !== state.applied) state.original = element.volume;
    const target = state.original * (level / 100);
    if (element.volume !== target) element.volume = target;
    state.applied = element.volume;
  }

  function update(value) {
    level = value;
    media.forEach((state, element) => apply(element, state));
  }

  function restore(element) {
    const state = media.get(element);
    if (element.volume === state.applied && element.volume !== state.original) {
      element.volume = state.original;
    }
    media.delete(element);
  }

  function report() {
    if (!media.size) {
      port?.disconnect();
      port = undefined;
      level = 100;
      return;
    }
    if (!port) {
      if (!api.runtime.id) return;
      const channel = api.runtime.connect({ name: "media" });
      port = channel;
      playing = undefined;
      channel.onMessage.addListener(message => {
        if (port === channel) update(message.level);
      });
      channel.onDisconnect.addListener(() => {
        if (port !== channel) return;
        port = undefined;
        update(100);
        reconnect = setTimeout(report, 3000);
      });
    }
    const active = [...media.keys()].some(element => !element.paused && !element.ended);
    if (playing !== active) {
      playing = active;
      port.postMessage({ playing });
    }
  }

  function add(element) {
    if (media.has(element)) return;
    const state = { original: element.volume, applied: element.volume };
    media.set(element, state);
    apply(element, state);
  }

  function scan(root) {
    if (root instanceof HTMLMediaElement) add(root);
    root.querySelectorAll("audio, video").forEach(add);
  }

  const observer = new MutationObserver(records => {
    const before = media.size;
    for (const record of records) {
      for (const node of record.addedNodes) {
        if (node.nodeType === Node.ELEMENT_NODE) scan(node);
      }
    }
    for (const element of media.keys()) {
      if (!element.isConnected) restore(element);
    }
    if (before || media.size) report();
  });

  for (const type of ["play", "pause", "ended", "volumechange"]) {
    document.addEventListener(type, event => {
      const element = event.target;
      if (!(element instanceof HTMLMediaElement) || !element.isConnected) return;
      add(element);
      if (type === "volumechange") apply(element, media.get(element));
      report();
    }, true);
  }

  function start() {
    observer.observe(document, { childList: true, subtree: true });
    scan(document);
    report();
  }
  window.addEventListener("pagehide", () => {
    observer.disconnect();
    clearTimeout(reconnect);
    for (const element of media.keys()) restore(element);
    report();
  });
  window.addEventListener("pageshow", event => { if (event.persisted) start(); });
  start();
})();
