/* Startup UI for the Godot Web export. Saves belong to IDBFS. */
(function (global) {
  "use strict";

  let signalFirstFrame;
  let showInitializationProgress;
  let saveEngine;

  function installSaveLifecycle(flush) {
    if (typeof saveEngine?.rtenv?.magicStoreFlushUserFS !== "function") return false;
    global.addEventListener("pagehide", () => flush());
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "hidden") flush();
    });
    return true;
  }

  function synchronizeSave(progressFile, done, version, started) {
    let pending;
    try {
      pending = saveEngine.rtenv.magicStoreFlushUserFS(progressFile);
    } catch {
      pending = Promise.reject();
    }
    const complete = ok => version === undefined ? done(ok) : done(ok, version, started);
    pending.then(error => complete(!error), () => complete(false));
  }

  function audioActivation() {
    const key = global.AudioContext ? "AudioContext" : "webkitAudioContext";
    const NativeContext = global[key];
    let context = null;
    let activated = false;
    function resume() {
      activated = true;
      if (context?.state === "suspended") context.resume().catch(() => {});
    }
    if (NativeContext) {
      global[key] = new Proxy(NativeContext, {
        construct(target, args, newTarget) {
          context = Reflect.construct(target, args, newTarget);
          if (activated) resume();
          return context;
        },
      });
    }
    global.magicStoreAudioState = () => context?.state ?? "unavailable";
    return resume;
  }

  async function dropOldWebCaches() {
    const page = new URL(".", global.location.href);
    const belongsToChannel = (value) => {
      const url = new URL(value);
      return url.origin === page.origin && url.pathname.startsWith(page.pathname) &&
        !url.pathname.slice(page.pathname.length).includes("/");
    };
    const workers = global.navigator.serviceWorker;
    let needsReload = false;
    if (workers) {
      for (const registration of await workers.getRegistrations()) {
        const worker = registration.active ?? registration.waiting ?? registration.installing;
        if (registration.scope === page.href && worker && belongsToChannel(worker.scriptURL) &&
            new URL(worker.scriptURL).pathname.endsWith(".service.worker.js")) {
          if (workers.controller?.scriptURL === worker.scriptURL) needsReload = true;
          await registration.unregister();
        }
      }
    }
    if (global.caches) {
      for (const name of await global.caches.keys()) {
        const cache = await global.caches.open(name);
        const gameRequests = (await cache.keys()).filter((request) =>
          belongsToChannel(request.url) &&
          /(?:index(?:[.-][^/]+)?\.(?:pck|wasm|js|html)|(?:core|world|oracle|music)-[0-9a-f]+\.pck)$/.test(
            new URL(request.url).pathname));
        await Promise.all(gameRequests.map((request) => cache.delete(request)));
        if (gameRequests.length && !(await cache.keys()).length) await global.caches.delete(name);
      }
    }
    if (needsReload) {
      const key = "magicstore-retired-worker:" + page.pathname;
      if (!global.sessionStorage.getItem(key)) {
        global.sessionStorage.setItem(key, "1");
        global.location.reload();
      }
    }
  }

  function afterBrowserPaint() {
    return new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  }

  function start(configuration, packs, threads, failure) {
    global.magicStorePackManifest = packs;
    const canvas = document.getElementById("canvas");
    const overlay = document.getElementById("loading");
    const cover = document.getElementById("loading-cover");
    const status = document.getElementById("status");
    const progress = document.getElementById("progress");
    const progressText = document.getElementById("progress-text");
    const retry = document.getElementById("retry");
    const door = document.getElementById("open-door");
    const unlockAudio = audioActivation();
    let opening = false;

    const coverFull = new Image();
    coverFull.onload = () => { cover.src = coverFull.src; };
    const upgradeCover = () => { coverFull.src = cover.dataset.full; };
    if (cover.complete) requestAnimationFrame(() => requestAnimationFrame(upgradeCover));
    else cover.addEventListener("load", () => requestAnimationFrame(upgradeCover), { once: true });

    const mainPack = packs.core?.file || configuration.mainPack || configuration.executable + ".pck";
    if (packs.core) configuration.fileSizes[mainPack] = packs.core.bytes;
    configuration.onProgress = (current, total) => {
      if (opening || total <= 0) return;
      progress.max = total;
      progress.value = Math.min(current, total);
      progressText.textContent = current / 1e6 < 0.05
        ? "0.0 / " + (total / 1e6).toFixed(1) + " MB"
        : (Math.min(current, total) / 1e6).toFixed(1) + " / " + (total / 1e6).toFixed(1) + " MB";
    };

    const coverIcons = new MutationObserver(() => {
      for (const icon of document.head.querySelectorAll('link[rel="icon"][href^="blob:"]')) icon.remove();
    });
    coverIcons.observe(document.head, { childList: true, subtree: true, attributes: true, attributeFilter: ["href"] });
    MagicStoreWheel.install(canvas);
    dropOldWebCaches().catch((error) => console.warn("Cache cleanup", error));
    retry.addEventListener("click", () => global.location.reload());
    function failed(error) {
      console.error(error);
      status.textContent = failure;
      progress.hidden = true;
      progressText.hidden = true;
      door.hidden = true;
      retry.hidden = false;
    }
    if (Engine.getMissingFeatures({ threads }).length) {
      failed("WebGL 2 / WebAssembly unavailable");
      return;
    }
    const engine = new Engine(configuration);
    saveEngine = engine;
    door.addEventListener("click", async () => {
      unlockAudio();
      opening = true;
      door.disabled = true;
      door.hidden = true;
      status.textContent = door.dataset.opening;
      progress.removeAttribute("value");
      progressText.hidden = true;
      showInitializationProgress = (fraction) => {
        progress.max = 1;
        progress.value = Math.min(1, Math.max(0, fraction));
        progressText.hidden = false;
        progressText.textContent = Math.round(progress.value * 100) + "%";
      };
      // Paint the loading paper before entering the WebAssembly main loop.
      await afterBrowserPaint();
      try {
        await Promise.all([
          new Promise((resolve) => { signalFirstFrame = resolve; }),
          engine.start({ canvas, args: ["--main-pack", mainPack, ...configuration.args] }),
        ]);
        // Godot has drawn the startup screen. Keep the card over the canvas until the browser can present it.
        await afterBrowserPaint();
        overlay.remove();
        global.MagicStoreFullscreen.setGameReady();
        canvas.focus();
      } catch (error) {
        failed(error);
      } finally {
        signalFirstFrame = undefined;
        showInitializationProgress = undefined;
      }
    });
    canvas.addEventListener("pointerdown", unlockAudio, { once: true });
    Promise.all([engine.init(configuration.executable), engine.preloadFile(mainPack, mainPack)])
      .then(() => { door.disabled = false; })
      .catch(failed);
  }

  global.MagicStoreBoot = {
    start,
    firstFrame: () => signalFirstFrame?.(),
    initializationProgress: (fraction) => showInitializationProgress?.(fraction),
    installSaveLifecycle,
    synchronizeSave,
  };
})(window);
