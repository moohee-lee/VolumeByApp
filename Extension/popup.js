const api = globalThis.browser ?? chrome;
const label = document.querySelector("#status");
const code = document.querySelector("#code");
const forget = document.querySelector("#forget");
document.documentElement.lang = api.i18n.getMessage("language");
for (const element of document.querySelectorAll("[data-i18n]")) {
  element.textContent = api.i18n.getMessage(element.dataset.i18n);
}
code.placeholder = api.i18n.getMessage("pasteCode");

async function refresh() {
  try {
    const { status, count } = await api.runtime.sendMessage({ type: "status" });
    label.textContent = status === "ready"
      ? api.i18n.getMessage("ready", String(count))
      : api.i18n.getMessage(status);
    forget.hidden = status === "unpaired";
  } catch (error) {
    label.textContent = api.i18n.getMessage("extensionError", error.message);
  }
}

async function configure(message) {
  try {
    const response = await api.runtime.sendMessage(message);
    if (response.error) throw new Error(response.error);
    code.value = "";
    await refresh();
  } catch (error) {
    label.textContent = api.i18n.getMessage("extensionError", error.message);
  }
}

document.querySelector("form").addEventListener("submit", event => {
  event.preventDefault();
  configure({ type: "pair", code: code.value.trim().toUpperCase() });
});
forget.addEventListener("click", () => configure({ type: "forget" }));
refresh();
setInterval(refresh, 1000);
