/* Startup UI for the Godot Web export. Saves belong to IDBFS. */
(function (global) {
  "use strict";

  let signalFirstFrame;
  let signalStartupFailure;
  let showInitializationProgress;
  let saveEngine;
  let prioritizeOraclePrefetch;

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
    let reserved = false;
    function syncAudioState() {
      if (!context || context.state === "closed") return;
      // Submit the new intent even if a previous suspend/resume is still pending.
      const shouldRun = activated && !global.document.hidden;
      (shouldRun ? context.resume() : context.suspend()).catch(() => {});
    }
    global.document.addEventListener("visibilitychange", () => {
      if (activated) syncAudioState();
    });
    function resume() {
      activated = true;
      // A click before Godot creates its context still has to use the browser gesture.
      if (NativeContext && !context) {
        try {
          context = new NativeContext();
          reserved = true;
        } catch {
          return;
        }
      }
      syncAudioState();
      return context;
    }
    if (NativeContext) {
      global[key] = new Proxy(NativeContext, {
        construct(target, args, newTarget) {
          if (reserved) {
            reserved = false;
            return context;
          }
          context = Reflect.construct(target, args, newTarget);
          syncAudioState();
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

  function oraclePriority(oracleFile) {
    if (!oracleFile) return () => {};
    const oracleUrl = new URL(oracleFile, global.location.href).href;
    let restore = () => {};
    return (enabled) => {
      restore();
      if (!enabled) return;
      const fetch = global.fetch;
      const prioritizedFetch = (input, options) => {
        const url = typeof input === "string" || input instanceof URL
          ? new URL(input, global.location.href).href
          : input?.url;
        if (url !== oracleUrl) return fetch.call(global, input, options);
        restore();
        return fetch.call(global, input, { ...options, priority: "low" });
      };
      restore = () => {
        if (global.fetch === prioritizedFetch) global.fetch = fetch;
        restore = () => {};
      };
      global.fetch = prioritizedFetch;
    };
  }

  function start(configuration, packs, threads, failure) {
    global.magicStorePackManifest = packs;
    prioritizeOraclePrefetch = oraclePriority(packs.oracle?.file);
    const canvas = document.getElementById("canvas");
    const overlay = document.getElementById("loading");
    const cover = document.getElementById("loading-cover");
    const status = document.getElementById("status");
    const progress = document.getElementById("progress");
    const progressText = document.getElementById("progress-text");
    const retry = document.getElementById("retry");
    const door = document.getElementById("open-door");
    const unlockAudio = audioActivation();
    const openingMusic = global.MagicStoreOpeningMusic?.create(configuration.openingMusic, configuration.persistentPaths?.[0]);
    global.magicStoreOpeningMusic = openingMusic;
    const readyLabel = door.dataset.ready || door.textContent;
    const lightingLabel = door.dataset.lighting || readyLabel;
    let ready = false;
    let openingRequested = false;
    let downloaded = false;
    canvas.inert = true;

    const coverFull = new Image();
    coverFull.onload = () => { cover.src = coverFull.src; };
    coverFull.fetchPriority = "low";

    const mainPack = packs.core?.file || configuration.mainPack || configuration.executable + ".pck";
    if (packs.core) configuration.fileSizes[mainPack] = packs.core.bytes;
    configuration.onProgress = (current, total) => {
      if (downloaded || total <= 0) return;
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
      openingMusic?.stop(0);
      console.error(error);
      status.hidden = false;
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

    async function reveal() {
      const duration = global.matchMedia("(prefers-reduced-motion: reduce)").matches
        ? 0
        : Number(overlay.dataset.fadeMs || 0);
      await overlay.animate({ opacity: [1, 0] }, { duration, fill: "forwards" }).finished;
      overlay.remove();
      canvas.inert = false;
      global.MagicStoreFullscreen.setGameReady();
      canvas.focus();
    }

    door.addEventListener("click", () => {
      const context = unlockAudio();
      openingMusic?.open(context);
      openingRequested = true;
      door.disabled = true;
      if (ready) {
        reveal().catch(failed);
      } else {
        door.hidden = true;
        status.textContent = door.dataset.opening;
      }
    });
    canvas.addEventListener("pointerdown", unlockAudio, { once: true });

    async function prepareTitle() {
      downloaded = true;
      showInitializationProgress = (fraction) => {
        progress.max = 1;
        progress.value = Math.min(1, Math.max(0, fraction));
        progressText.textContent = Math.round(progress.value * 100) + "%";
      };
      showInitializationProgress(0);
      door.textContent = lightingLabel;
      door.disabled = false;

      // Give the lighting state a paint before the engine can occupy the UI
      // thread. Optional cover and audio work cannot delay engine start.
      await afterBrowserPaint();
      try {
        await Promise.all([
          new Promise((resolve, reject) => {
            signalFirstFrame = resolve;
            signalStartupFailure = reject;
          }),
          engine.start({ canvas, focusCanvas: false, args: ["--main-pack", mainPack, ...configuration.args] }),
        ]);
        if (!openingRequested) {
          coverFull.src = cover.dataset.full;
          openingMusic?.prefetch();
        }
        // Let the browser composite the startup frame under the opaque loading card.
        await afterBrowserPaint();
        ready = true;
        if (openingRequested) {
          await reveal();
        } else {
          status.hidden = true;
          door.textContent = readyLabel;
        }
      } finally {
        signalFirstFrame = undefined;
        signalStartupFailure = undefined;
        showInitializationProgress = undefined;
      }
    }

    // Engine.init starts the official loader's streaming WASM instantiation.
    // Register core concurrently and start as soon as both dependencies settle.
    const initialized = engine.init(configuration.executable);
    initialized.then(() => openingMusic?.restoreVolume(), () => {});
    const core = engine.preloadFile(mainPack, mainPack);
    Promise.all([initialized, core])
      .then(prepareTitle)
      .catch(failed);
  }

  global.MagicStoreBoot = {
    start,
    firstFrame: () => signalFirstFrame?.(),
    startupFailed: (message) => signalStartupFailure?.(new Error(message)),
    initializationProgress: (fraction) => showInitializationProgress?.(fraction),
    installSaveLifecycle,
    synchronizeSave,
    oraclePrefetchPriority: (enabled) => prioritizeOraclePrefetch?.(enabled),
  };
})(window);
