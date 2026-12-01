/* Fullscreen and its one-time title hint are owned by the Web shell. */
(function (global) {
  "use strict";

  const button = document.getElementById("fullscreen-toggle");
  const hint = document.getElementById("fullscreen-hint");
  const fallback = document.getElementById("fullscreen-fallback");
  const embedded = global.self !== global.top;
  const hintKey = "magicstore:fullscreen-title-hint";
  let pending = false;
  let gameReady = false;
  let titleVisible = false;
  let hintHandled = false;

  function sync() {
    const active = Boolean(document.fullscreenElement);
    const visibleHeight = Math.min(global.innerHeight, global.visualViewport?.height ?? global.innerHeight);
    button.hidden = !active && !embedded && visibleHeight >= Number(button.dataset.shortHeight);
    const label = active ? button.dataset.exit : button.dataset.enter;
    if (button.textContent !== label) button.textContent = label;
    if (active || button.hidden) fallback.hidden = true;
  }

  async function toggle() {
    if (pending) return;
    pending = true;
    fallback.hidden = true;
    try {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await document.documentElement.requestFullscreen();
    } catch {
      fallback.hidden = false;
    } finally {
      pending = false;
    }
  }

  function maybeShowHint() {
    if (!gameReady || !titleVisible || hintHandled) return;
    hintHandled = true;
    try {
      if (global.localStorage.getItem(hintKey) !== null) return;
      global.localStorage.setItem(hintKey, "1");
    } catch {
      // Embedded pages can still show the hint when browser storage is blocked.
    }
    hint.hidden = false;
  }

  hint.addEventListener("animationend", () => { hint.hidden = true; });
  button.addEventListener("click", toggle);
  document.addEventListener("fullscreenchange", sync);
  global.addEventListener("resize", sync);
  global.visualViewport?.addEventListener("resize", sync);
  global.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || !document.fullscreenElement) return;
    event.preventDefault();
    event.stopPropagation();
    toggle();
  }, true);

  global.MagicStoreFullscreen = {
    setGameReady() {
      gameReady = true;
      maybeShowHint();
    },
    setTitleVisible(visible) {
      titleVisible = visible;
      if (visible) maybeShowHint();
      else hint.hidden = true;
    },
  };
  sync();
})(window);
