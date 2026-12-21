const api = globalThis.browser ?? chrome;
const label = document.querySelector("#status");
const code = document.querySelector("#code");
const forget = document.querySelector("#forget");
const messages = {
  unpaired: "연결 코드가 필요합니다",
  invalid: "코드가 일치하지 않습니다",
  offline: "앱을 실행하세요 · 자동 재연결 중",
  connecting: "연결 중…",
  verified: "연결 확인 중…"
};

async function refresh() {
  try {
    const { status, count } = await api.runtime.sendMessage({ type: "status" });
    label.textContent = status === "ready" ? `연결됨 · 미디어 탭 ${count}개` : messages[status];
    forget.hidden = status === "unpaired";
  } catch (error) {
    label.textContent = `확장 오류: ${error.message}`;
  }
}

async function configure(message) {
  try {
    const response = await api.runtime.sendMessage(message);
    if (response.error) throw new Error(response.error);
    code.value = "";
    await refresh();
  } catch (error) {
    label.textContent = error.message;
  }
}

document.querySelector("form").addEventListener("submit", event => {
  event.preventDefault();
  configure({ type: "pair", code: code.value.trim().toUpperCase() });
});
forget.addEventListener("click", () => configure({ type: "forget" }));
refresh();
setInterval(refresh, 1000);
