/* Optional title audio played by the browser until Godot has the music pack. */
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
    if (!config?.file) return null;

    let phase = "waiting";
    let context;
    let payload;
    let decoding;
    let controller;
    let requested = false;
    let preference = Promise.resolve();
    let synchronizedVolume = false;
    let level = config.volume;
    let source;
    let fade;
    let volume;
    let startedAt;
    let onTitleStart;
    let handoffTimer = null;

    function applyVolume(value) {
      level = value;
      if (volume) volume.gain.setValueAtTime(level, context.currentTime);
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

    function dismiss() {
      phase = "finished";
      onTitleStart = undefined;
      global.clearTimeout(handoffTimer);
      handoffTimer = null;
      controller?.abort();
      payload = undefined;
      if (source && startedAt !== undefined) {
        volume.gain.setValueAtTime(0, context.currentTime);
        source.stop(context.currentTime);
      }
    }

    function unavailable() {
      if (phase === "finished") return;
      const start = onTitleStart;
      dismiss();
      if (start) global.queueMicrotask(() => start(0, 0));
    }

    function scheduleHandoff() {
      if (phase !== "playing" || !onTitleStart || handoffTimer !== null) return;
      const remaining = Math.max(0, startedAt + config.fade_in_seconds - context.currentTime);
      handoffTimer = global.setTimeout(() => {
        handoffTimer = null;
        if (context.currentTime < startedAt + config.fade_in_seconds) {
          scheduleHandoff();
          return;
        }
        const start = onTitleStart;
        onTitleStart = undefined;
        phase = "handoff";
        start((context.currentTime - startedAt) % source.buffer.duration, config.crossfade_seconds);
      }, Math.ceil(remaining * 1000));
    }

    function acknowledgeHandoff() {
      if (phase !== "handoff") return;
      const now = context.currentTime;
      const end = now + config.crossfade_seconds;
      fade.gain.setValueAtTime(1, now);
      fade.gain.linearRampToValueAtTime(0, end);
      source.stop(end);
      phase = "finished";
    }

    function waitForTitle(trackId, start) {
      if (phase === "finished") return false;
      if (trackId !== config.track_id) {
        dismiss();
        return false;
      }
      onTitleStart = start;
      scheduleHandoff();
      return true;
    }

    function startBrowserAudio(buffer) {
      const now = context.currentTime;
      source = context.createBufferSource();
      source.buffer = buffer;
      source.loop = true;
      fade = context.createGain();
      volume = context.createGain();
      source.connect(fade);
      fade.connect(volume);
      volume.connect(context.destination);
      source.onended = () => {
        source.disconnect();
        fade.disconnect();
        volume.disconnect();
        source = undefined;
        fade = undefined;
        volume = undefined;
      };
      fade.gain.setValueAtTime(0, now);
      fade.gain.linearRampToValueAtTime(1, now + config.fade_in_seconds);
      volume.gain.setValueAtTime(level, now);
      source.start(now);
      startedAt = now;
      phase = "playing";
      scheduleHandoff();
    }

    function decodeIfReady() {
      if (phase !== "waiting" || !context || !payload) return;
      phase = "decoding";
      // Invoke from the click task itself whenever the payload is already available.
      let timer;
      try {
        const prepared = context.decodeAudioData(payload).then(async (buffer) => {
          await preference;
          if (phase === "decoding") startBrowserAudio(buffer);
        });
        const deadline = new Promise((resolve) => {
          timer = global.setTimeout(() => {
            unavailable();
            resolve();
          }, config.timeout_seconds * 1000);
        });
        decoding = Promise.race([prepared, deadline]).catch(unavailable).finally(() => {
          global.clearTimeout(timer);
        });
      } catch {
        unavailable();
      }
      payload = undefined;
    }

    function prefetch() {
      if (requested || phase === "finished") return;
      requested = true;
      controller = new AbortController();
      const timeout = global.setTimeout(() => controller?.abort(), config.timeout_seconds * 1000);
      global.fetch(new URL(config.file, global.location.href), { priority: "low", signal: controller.signal })
        .then((response) => {
          if (!response.ok) throw new Error("Opening music is unavailable");
          return response.arrayBuffer();
        }).then((binary) => {
          if (phase === "finished") return;
          payload = decodePayload(binary, config.bytes);
          decodeIfReady();
        }).catch(unavailable).finally(() => {
          global.clearTimeout(timeout);
          controller = undefined;
        });
    }

    function open(audioContext) {
      if (phase !== "waiting") return;
      if (!audioContext) {
        unavailable();
        return;
      }
      context = audioContext;
      prefetch();
      decodeIfReady();
    }

    // If the player already clicked with the complete payload, schedule the audio
    // before WebAssembly's synchronous entry can block the decode continuation.
    async function beforeEngineStart() {
      if (phase !== "decoding") return;
      let timer;
      try {
        await Promise.race([decoding, new Promise((resolve) => {
          timer = global.setTimeout(resolve, config.fade_in_seconds * 1000);
        })]);
      } finally {
        global.clearTimeout(timer);
      }
    }

    return { prefetch, restoreVolume, open, beforeEngineStart, setVolume, waitForTitle, acknowledgeHandoff, dismiss };
  }

  global.MagicStoreOpeningMusic = { create };
})(window);
