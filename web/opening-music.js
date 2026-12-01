/* Web Audio music playback with a Godot fallback for unavailable tracks. */
(function (global) {
  "use strict";

  function settingsVolume(text) {
    let audioSection = false;
    for (const rawLine of text.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (line.startsWith("[")) audioSection = line === "[audio]";
      if (!audioSection) continue;
      const match = /^music\s*=\s*(\S+)$/.exec(line);
      if (match) {
        const value = Number(match[1]);
        return Number.isFinite(value) && value >= 0 && value <= 1 ? value : null;
      }
    }
    return null;
  }

  function storedVolume(mount, file) {
    if (!global.indexedDB || !mount || !file?.startsWith(mount + "/")) return Promise.resolve(null);
    // Godot's Web template restores desktop-style ConfigFile files into IDBFS.
    return new Promise((resolve) => {
      const opening = global.indexedDB.open(mount);
      opening.onupgradeneeded = () => opening.transaction.abort();
      opening.onerror = () => resolve(null);
      opening.onblocked = () => resolve(null);
      opening.onsuccess = () => {
        const db = opening.result;
        try {
          const lookup = db.transaction("FILE_DATA").objectStore("FILE_DATA").get(file);
          lookup.onsuccess = () => {
            const contents = lookup.result?.contents;
            try {
              resolve(contents ? settingsVolume(new TextDecoder().decode(contents)) : null);
            } catch {
              resolve(null);
            }
          };
          lookup.onerror = () => resolve(null);
        } catch {
          resolve(null);
        } finally {
          db.close();
        }
      };
    });
  }

  function decodePayload(binary, bytes) {
    const data = new Uint8Array(binary);
    if (data.length !== bytes || String.fromCharCode(...data.subarray(0, 4)) !== "MSB1") {
      throw new Error("Invalid opening music binary");
    }
    return data.subarray(4).map((byte) => byte ^ 0xa5).buffer;
  }

  function create(config, mount) {
    if (!config?.tracks) return null;

    const unavailableTracks = new Set();
    const timeoutMs = config.timeout_seconds * 1000;
    let automaticTitle = true;
    let opened = false;
    let context;
    let prefetchedTitle;
    let pending;
    let decoding;
    let active;
    let retiring;
    let master;
    let preference = Promise.resolve();
    let synchronizedVolume = false;
    let level = config.volume;

    function assetFor(trackId) {
      if (typeof trackId !== "string" || !Object.hasOwn(config.tracks, trackId)) return null;
      const asset = config.tracks[trackId];
      return typeof asset?.file === "string" && asset.file && Number.isInteger(asset.bytes) && asset.bytes > 4
        ? asset
        : null;
    }

    function fadeLength(seconds) {
      return Number.isFinite(seconds) && seconds > 0 ? seconds : 0;
    }

    function applyVolume(value) {
      level = value;
      if (master) master.gain.setValueAtTime(level, context.currentTime);
    }

    function setVolume(value, muted) {
      if (!Number.isFinite(value) || value < 0 || value > 1) return;
      synchronizedVolume = true;
      applyVolume(muted ? 0 : value);
    }

    function restoreVolume() {
      preference = storedVolume(mount, config.settings_file).then((value) => {
        if (!synchronizedVolume && value !== null) applyVolume(value);
      }).catch(() => {});
    }

    function rampGain(voice, target, seconds, now) {
      const { ramp } = voice;
      let current = 0;
      if (ramp) {
        const fraction = now >= ramp.end ? 1 : (now - ramp.start) / (ramp.end - ramp.start);
        current = ramp.from + (ramp.to - ramp.from) * Math.max(0, fraction);
      }
      const gain = voice.fade.gain;
      gain.cancelScheduledValues(now);
      gain.setValueAtTime(seconds ? current : target, now);
      if (seconds) gain.linearRampToValueAtTime(target, now + seconds);
      voice.ramp = { from: current, to: target, start: now, end: now + seconds };
    }

    function releaseVoice(voice) {
      voice.source.onended = null;
      voice.source.disconnect();
      voice.fade.disconnect();
      if (retiring === voice) retiring = undefined;
      if (active === voice) active = undefined;
    }

    function retireCurrent(seconds, now) {
      if (!active && seconds) return;
      if (retiring) {
        retiring.source.stop(now);
        releaseVoice(retiring);
      }
      if (!active) return;
      retiring = active;
      active = undefined;
      rampGain(retiring, 0, seconds, now);
      retiring.source.stop(now + seconds);
      if (!seconds) releaseVoice(retiring);
    }

    function startVoice(request, buffer) {
      const now = context.currentTime;
      if (!master) {
        master = context.createGain();
        master.gain.setValueAtTime(level, now);
        master.connect(context.destination);
      }

      const source = context.createBufferSource();
      const fade = context.createGain();
      const voice = { trackId: request.trackId, source, fade };
      source.buffer = buffer;
      source.loop = true;
      source.onended = () => releaseVoice(voice);
      try {
        retireCurrent(request.fadeOut, now);
        source.connect(fade);
        fade.connect(master);
        rampGain(voice, 1, request.fadeIn, now);
        source.start(now);
        active = voice;
      } catch (error) {
        releaseVoice(voice);
        throw error;
      }
    }

    function clearDownload(request) {
      global.clearTimeout(request.timer);
      request.controller = undefined;
    }

    function cancel(request) {
      if (!request) return;
      request.controller?.abort();
      clearDownload(request);
      request.bytes = undefined;
    }

    function isCurrent(request) {
      return request === pending || request === prefetchedTitle;
    }

    function failed(request, notify) {
      if (!isCurrent(request)) return;
      unavailableTracks.add(request.trackId);
      cancel(request);
      if (request === prefetchedTitle) prefetchedTitle = undefined;
      if (request !== pending) return;
      pending = undefined;
      if (context && context.state !== "closed") retireCurrent(request.fadeOut, context.currentTime);
      if (notify && typeof request.onUnavailable === "function") request.onUnavailable();
    }

    function decodePending(notify = true) {
      const request = pending;
      if (!context || decoding || !request?.bytes) return true;
      let prepared;
      try {
        prepared = context.decodeAudioData(request.bytes);
      } catch {
        failed(request, notify);
        return false;
      }
      request.bytes = undefined;

      // Only one current decode can retain audio data here. Old results cannot start voices.
      let timer;
      const deadline = new Promise((_, reject) => {
        timer = global.setTimeout(() => reject(new Error("Music decode timed out")), timeoutMs);
      });
      decoding = Promise.race([
        Promise.resolve(prepared).then(async (buffer) => {
          await preference;
          return buffer;
        }),
        deadline,
      ]).then((buffer) => {
        if (request !== pending) return;
        startVoice(request, buffer);
        pending = undefined;
      }).catch(() => failed(request, true)).finally(() => {
        global.clearTimeout(timer);
        decoding = undefined;
        decodePending();
      });
      return true;
    }

    function download(request, priority) {
      const controller = new AbortController();
      request.controller = controller;
      request.timer = global.setTimeout(() => failed(request, true), timeoutMs);
      try {
        global.fetch(new URL(request.asset.file, global.location.href), {
          priority, signal: controller.signal,
        }).then((response) => {
          if (!response.ok) throw new Error("Music is unavailable");
          return response.arrayBuffer();
        }).then((binary) => {
          if (!isCurrent(request)) return;
          request.bytes = decodePayload(binary, request.asset.bytes);
          decodePending();
        }).catch(() => failed(request, true)).finally(() => clearDownload(request));
        return true;
      } catch {
        failed(request, false);
        return false;
      }
    }

    function prefetch() {
      const trackId = config.track_id;
      const asset = assetFor(trackId);
      if (!asset || !automaticTitle || prefetchedTitle || unavailableTracks.has(trackId)) return;
      prefetchedTitle = { trackId, asset };
      download(prefetchedTitle, "low");
    }

    function play(trackId, fadeInSeconds, fadeOutSeconds, onUnavailable) {
      const openingSelection = automaticTitle && trackId === config.track_id;
      automaticTitle = false;
      if (pending && pending.trackId === trackId) {
        pending.onUnavailable = onUnavailable;
        return true;
      }

      cancel(pending);
      pending = undefined;
      const fadeOut = fadeLength(fadeOutSeconds);
      if (active && active.trackId === trackId && context?.state !== "closed") return true;

      const asset = assetFor(trackId);
      const candidate = prefetchedTitle;
      prefetchedTitle = undefined;
      if (candidate && candidate.trackId !== trackId) cancel(candidate);
      if (!asset || unavailableTracks.has(trackId) || (opened && (!context || context.state === "closed"))) {
        cancel(candidate);
        if (context && context.state !== "closed") retireCurrent(fadeOut, context.currentTime);
        return false;
      }

      const warmTitle = candidate?.trackId === trackId;
      pending = warmTitle ? candidate : { trackId, asset };
      pending.fadeIn = fadeLength(openingSelection ? config.fade_in_seconds : fadeInSeconds);
      pending.fadeOut = fadeOut;
      pending.onUnavailable = onUnavailable;
      return warmTitle ? decodePending(false) : download(pending, trackId === config.track_id ? "low" : "auto");
    }

    function stop(fadeOutSeconds) {
      automaticTitle = false;
      cancel(prefetchedTitle);
      cancel(pending);
      prefetchedTitle = undefined;
      pending = undefined;
      if (context && context.state !== "closed") retireCurrent(fadeLength(fadeOutSeconds), context.currentTime);
    }

    function open(audioContext) {
      if (opened) return;
      if (automaticTitle) prefetch();
      opened = true;
      context = audioContext;
      if (!context || context.state === "closed") {
        if (pending) failed(pending, true);
        stop(0);
        return;
      }
      if (automaticTitle) play(config.track_id, config.fade_in_seconds, 0);
      else decodePending();
    }

    // If the click occurred on the lighting screen, give the already-started
    // decode a bounded chance to schedule before the synchronous WASM entry.
    async function beforeEngineStart() {
      if (!decoding) return;
      let timer;
      try {
        await Promise.race([decoding, new Promise((resolve) => {
          timer = global.setTimeout(resolve, config.fade_in_seconds * 1000);
        })]);
      } finally {
        global.clearTimeout(timer);
      }
    }

    return { prefetch, restoreVolume, open, beforeEngineStart, play, stop, setVolume };
  }

  global.MagicStoreOpeningMusic = { create };
})(window);
