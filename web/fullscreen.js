/* Fullscreen and the phone rotation fallback belong to the Web shell. */
(function (global) {
  "use strict";

  const stage = document.getElementById("game-stage");
  const canvas = document.getElementById("canvas");
  const button = document.getElementById("fullscreen-toggle");
  const hint = document.getElementById("fullscreen-hint");
  const fallback = document.getElementById("fullscreen-fallback");
  const prompt = document.getElementById("landscape-prompt");
  const enter = document.getElementById("landscape-enter");
  const instruction = document.getElementById("landscape-instruction");
  const rotationHint = document.getElementById("rotation-hint");
  const embedded = global.self !== global.top;
  const coarsePointer = global.matchMedia("(any-pointer: coarse)");
  const hintKey = "magicstore:fullscreen-title-hint";
  let pending = false;
  let landscapeFullscreen = false;
  let rotationRequested = false;
  let gameReady = false;
  let titleVisible = false;
  let hintHandled = false;

  // Godot uses the authored backing size with canvasResizePolicy 0.
  function syncCanvas() {
    const width = Math.floor(canvas.clientWidth * global.devicePixelRatio);
    const height = Math.floor(canvas.clientHeight * global.devicePixelRatio);
    if (width > 0 && canvas.width !== width) canvas.width = width;
    if (height > 0 && canvas.height !== height) canvas.height = height;
  }

  function watchDpr() {
    const resolution = global.matchMedia("(resolution: " + global.devicePixelRatio + "dppx)");
    resolution.addEventListener("change", () => {
      syncCanvas();
      watchDpr();
    }, { once: true });
  }

  function portrait() {
    return global.innerHeight > global.innerWidth;
  }

  function sync() {
    const active = Boolean(document.fullscreenElement);
    if (!active && landscapeFullscreen) {
      landscapeFullscreen = false;
      try { global.screen.orientation?.unlock?.(); } catch { /* Orientation control is optional. */ }
    }

    const rotated = rotationRequested && portrait();
    if (rotated !== stage.hasAttribute("data-rotated")) {
      stage.toggleAttribute("data-rotated", rotated);
      rotationHint.hidden = !rotated;
    }
    const touch = global.navigator.maxTouchPoints > 0 || coarsePointer.matches;
    const offer = touch && portrait() && global.innerWidth < Number(enter.dataset.shortEdge) && !active && !rotationRequested;
    const waiting = active && landscapeFullscreen && portrait();
    prompt.hidden = !offer && !waiting;
    enter.hidden = !offer;
    const message = waiting ? instruction.dataset.wait : instruction.dataset.offer;
    if (instruction.textContent !== message) instruction.textContent = message;

    const visibleHeight = Math.min(global.innerHeight, global.visualViewport?.height ?? global.innerHeight);
    button.hidden = offer || (!active && !rotationRequested && !embedded && visibleHeight >= Number(button.dataset.shortHeight));
    const label = active ? button.dataset.exit : rotationRequested ? button.dataset.exitRotation : button.dataset.enter;
    if (button.textContent !== label) button.textContent = label;
    if (active || rotationRequested || button.hidden) fallback.hidden = true;
    if (offer || waiting || rotationRequested) hint.hidden = true;
    syncCanvas();
    maybeShowHint();
  }

  async function toggle(forLandscape) {
    if (pending) return;
    pending = true;
    fallback.hidden = true;
    try {
      if (document.fullscreenElement) {
        await document.exitFullscreen();
      } else if (rotationRequested) {
        rotationRequested = false;
      } else {
        await document.documentElement.requestFullscreen();
        if (forLandscape && document.fullscreenElement) {
          landscapeFullscreen = true;
          try {
            Promise.resolve(global.screen.orientation?.lock?.("landscape")).catch(() => {});
          } catch { /* The user can turn the phone manually. */ }
        }
      }
    } catch {
      if (forLandscape) rotationRequested = true;
      else fallback.hidden = false;
    } finally {
      pending = false;
      sync();
      if (gameReady && prompt.hidden) canvas.focus({ preventScroll: true });
    }
  }

  function maybeShowHint() {
    if (!gameReady || !titleVisible || hintHandled || !prompt.hidden || rotationRequested || landscapeFullscreen) return;
    hintHandled = true;
    try {
      if (global.localStorage.getItem(hintKey) !== null) return;
      global.localStorage.setItem(hintKey, "1");
    } catch {
      // Embedded pages can still show the hint when browser storage is blocked.
    }
    hint.hidden = false;
  }

  // Godot subtracts the canvas DOM bounds and scales to its backing pixels.
  // Project the inverse quarter-turn into those same DOM bounds before its
  // input handlers read the event. The browser still handles native hit testing.
  function rotateInput(point, rect) {
    const xRatio = rect.width / rect.height;
    const yRatio = rect.height / rect.width;
    const clientX = rect.left + (point.clientY - rect.top) * xRatio;
    const clientY = rect.top + (rect.right - point.clientX) * yRatio;
    Object.defineProperties(point, {
      clientX: { value: clientX, configurable: true },
      clientY: { value: clientY, configurable: true },
    });
    if ("movementX" in point) {
      const movementX = point.movementY * xRatio;
      const movementY = -point.movementX * yRatio;
      Object.defineProperties(point, {
        movementX: { value: movementX, configurable: true },
        movementY: { value: movementY, configurable: true },
      });
    }
  }

  for (const type of ["mousedown", "mouseup", "pointermove", "wheel"]) {
    global.addEventListener(type, (event) => {
      if (!stage.hasAttribute("data-rotated")) return;
      const rect = canvas.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) rotateInput(event, rect);
    }, true);
  }
  for (const type of ["touchstart", "touchmove", "touchend", "touchcancel"]) {
    canvas.addEventListener(type, (event) => {
      if (!stage.hasAttribute("data-rotated")) return;
      const rect = canvas.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      for (const touch of event.changedTouches) rotateInput(touch, rect);
    }, { capture: true, passive: true });
  }

  hint.addEventListener("animationend", () => { hint.hidden = true; });
  rotationHint.addEventListener("animationend", () => { rotationHint.hidden = true; });
  button.addEventListener("click", () => toggle(false));
  enter.addEventListener("click", () => toggle(true));
  document.addEventListener("fullscreenchange", sync);
  global.addEventListener("resize", sync);
  global.visualViewport?.addEventListener("resize", sync);
  coarsePointer.addEventListener("change", sync);
  new ResizeObserver(syncCanvas).observe(canvas);
  watchDpr();
  global.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || (!document.fullscreenElement && !rotationRequested)) return;
    event.preventDefault();
    event.stopPropagation();
    toggle(false);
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
