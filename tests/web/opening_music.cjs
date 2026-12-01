const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const metadata = {
  track_id: "title",
  tracks: Object.fromEntries(["title", "shop", "ending"].map(id => [id, { file: id + ".bin", bytes: 6 }])),
  volume: 0.5, fade_in_seconds: 1, timeout_seconds: 120,
};

function harness(storedConfig) {
  const requests = [];
  const timers = new Map();
  let timerId = 0;
  const sources = [];
  const gains = [];
  const context = {
    currentTime: 0,
    destination: {},
    createBufferSource() {
      const source = {
        connect(node) { this.output = node; },
        disconnect() { this.disconnected = true; },
        start(time) { this.started = time; },
        stop(time) { this.stopped = time; },
      };
      sources.push(source);
      return source;
    },
    createGain() {
      const gain = {
        gain: {
          events: [],
          cancelScheduledValues(time) { this.events.push(["cancel", time]); },
          setValueAtTime(value, time) { this.events.push(["set", value, time]); },
          linearRampToValueAtTime(value, time) { this.events.push(["ramp", value, time]); },
        },
        connect(node) { this.output = node; },
        disconnect() { this.disconnected = true; },
      };
      gains.push(gain);
      return gain;
    },
    decodeAudioData(bytes) {
      assert.deepEqual(Array.from(new Uint8Array(bytes)), [9, 17]);
      this.decodeCalls = (this.decodeCalls ?? 0) + 1;
      return Promise.resolve({ duration: 5 });
    },
  };
  const window = {
    setTimeout(fn, ms) { timers.set(++timerId, { fn, ms }); return timerId; },
    clearTimeout(id) { timers.delete(id); },
    queueMicrotask,
    location: { href: "https://test.example/preview/index.html" },
    fetch(url, { priority, signal }) {
      return new Promise((resolve) => requests.push({ file: url.pathname.split("/").at(-1), priority, signal, resolve }));
    },
  };
  if (storedConfig) {
    window.indexedDB = {
      open(mount) {
        assert.equal(mount, "/userfs/Preview");
        const opening = {
          result: {
            transaction(store) {
              assert.equal(store, "FILE_DATA");
              return this;
            },
            objectStore() { return this; },
            get(file) {
              assert.equal(file, "/userfs/Preview/presentation.cfg");
              const lookup = { result: { contents: new TextEncoder().encode(storedConfig) } };
              queueMicrotask(() => lookup.onsuccess());
              return lookup;
            },
            close() {},
          },
        };
        queueMicrotask(() => opening.onsuccess());
        return opening;
      },
    };
  }
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../web/opening-music.js"), "utf8"), {
    window, URL, Uint8Array, ArrayBuffer, AbortController, TextDecoder,
  });
  return {
    outlet: window.MagicStoreOpeningMusic, context, sources, gains, requests,
    release(file, ok = true, index = 0) {
      requests.filter(request => request.file === file)[index].resolve({
        ok,
        arrayBuffer: async () => Uint8Array.from([77, 83, 66, 49, 9 ^ 0xa5, 17 ^ 0xa5]).buffer,
      });
    },
    expireTimers() {
      for (const [id, timer] of [...timers]) {
        if (timers.delete(id)) timer.fn();
      }
    },
  };
}

const flush = () => new Promise((resolve) => setImmediate(resolve));

async function startTitle(h, music) {
  music.prefetch();
  h.release("title.bin");
  await flush();
  music.open(h.context);
  await flush();
}

test("title prefetch survives a pre-open game request and the gesture starts it once", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  music.prefetch();
  assert.equal(music.play("title", 10, 0, assert.fail), true);
  h.release("title.bin");
  await flush();
  assert.equal(h.context.decodeCalls, undefined);
  assert.deepEqual(h.requests.map(({ file, priority }) => [file, priority]), [["title.bin", "low"]]);
  music.open(h.context);
  assert.equal(h.context.decodeCalls, 1);
  await flush();
  const [title] = h.sources;
  assert.equal(title.loop, true);
  assert.equal(title.started, 0);
  assert.deepEqual(title.output.gain.events.slice(-2), [["set", 0, 0], ["ramp", 1, 1]]);
  assert.deepEqual(title.output.output.gain.events, [["set", 0.5, 0]]);
  h.context.currentTime = 2;
  assert.equal(music.play("title", 10, 10, assert.fail), true);
  assert.equal(h.sources.length, 1);
  assert.equal(h.requests.length, 1);
  assert.equal(title.stopped, undefined);
});

test("every new selection uses the audio clock and at most two connected voices", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  await startTitle(h, music);
  const [title] = h.sources;
  h.context.currentTime = 0.4;
  assert.equal(music.play("shop", 1.25, 0.5, assert.fail), true);
  assert.equal(title.stopped, undefined);

  h.release("shop.bin");
  await flush();
  const shop = h.sources[1];
  assert.equal(shop.started, 0.4);
  assert.equal(title.stopped, 0.9);
  assert.deepEqual(title.output.gain.events.slice(-2), [["set", 0.4, 0.4], ["ramp", 0, 0.9]]);
  assert.deepEqual(shop.output.gain.events.slice(-2), [["set", 0, 0.4], ["ramp", 1, 1.65]]);
  assert.equal(shop.output.output, title.output.output);

  h.context.currentTime = 0.6;
  assert.equal(music.play("ending", 0, 0.5, assert.fail), true);
  h.release("ending.bin");
  await flush();
  const ending = h.sources[2];
  assert.equal(title.disconnected, true);
  assert.equal(ending.started, 0.6);
  assert.deepEqual(ending.output.gain.events.at(-1), ["set", 1, 0.6]);
  assert.equal(h.sources.filter(source => !source.disconnected).length, 2);

  music.stop(0);
  assert(h.sources.every(source => source.disconnected));
  assert.equal(music.play("ending", 0, 0, assert.fail), true);
  h.release("ending.bin", true, 1);
  await flush();
  assert.notEqual(h.sources[3], ending);
  assert.equal(h.sources[3].started, 0.6);
});

test("only the latest deferred failure invokes its fallback exactly once", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  await startTitle(h, music);
  const calls = [];
  assert.equal(music.play("shop", 0, 0.25, assert.fail), true);
  assert.equal(music.play("ending", 0, 0.25, assert.fail), true);
  assert.equal(h.requests[1].signal.aborted, true);
  assert.equal(music.play("ending", 0, 0.25, (...args) => calls.push(args)), true);
  assert.equal(h.requests.filter(request => request.file === "ending.bin").length, 1);
  h.release("shop.bin", false);
  h.release("ending.bin", false);
  await flush();
  assert.deepEqual(calls, [[]]);
  assert.equal(music.play("ending", 0, 0, assert.fail), false);
  assert.equal(music.play("unknown", 0, 0, assert.fail), false);
  assert.equal(music.play(undefined, 0, 0, assert.fail), false);
  assert.equal(h.sources.length, 1);
  assert(h.sources[0].stopped < 1);
});

test("an unavailable prefetched title declines synchronously and an application stop cancels before-open audio", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  assert.equal(h.outlet.create(null), null);
  music.prefetch();
  h.release("title.bin", false);
  await flush();
  assert.equal(music.play("title", 0, 0, assert.fail), false);
  music.open(h.context);
  assert.equal(h.sources.length, 0);

  const stopped = harness();
  const stoppedMusic = stopped.outlet.create(metadata);
  stoppedMusic.prefetch();
  stoppedMusic.stop(0);
  assert.equal(stopped.requests[0].signal.aborted, true);
  stopped.release("title.bin");
  stoppedMusic.open(stopped.context);
  await flush();
  assert.equal(stopped.context.decodeCalls, undefined);
});

test("a saved mute applies before the first sound and later changes reach all voices", async () => {
  const h = harness("[audio]\nui=0.45\nmusic=0.0\n");
  const music = h.outlet.create({
    ...metadata, settings_file: "/userfs/Preview/presentation.cfg",
  }, "/userfs/Preview");
  music.restoreVolume();
  await startTitle(h, music);
  const master = h.sources[0].output.output;
  assert.deepEqual(master.gain.events, [["set", 0, 0]]);
  music.play("shop", 1, 1, assert.fail);
  h.release("shop.bin");
  await flush();
  assert.equal(h.sources[1].output.output, master);
  music.setVolume(0.25, false);
  assert.deepEqual(master.gain.events.at(-1), ["set", 0.25, 0]);
  music.setVolume(0.25, true);
  assert.deepEqual(master.gain.events.at(-1), ["set", 0, 0]);
});

test("a stalled decode releases the latest fallback without playing a stale buffer", async () => {
  const h = harness();
  let resolveDecode;
  h.context.decodeAudioData = () => new Promise(resolve => { resolveDecode = resolve; });
  const music = h.outlet.create(metadata);
  const failures = [];
  music.prefetch();
  music.play("title", 1, 0, (...args) => failures.push(args));
  h.release("title.bin");
  await flush();
  music.open(h.context);
  h.expireTimers();
  await flush();
  assert.deepEqual(failures, [[]]);
  resolveDecode({ duration: 5 });
  await flush();
  assert.equal(h.sources.length, 0);
});


test("the shared audio context follows page visibility with no music bundle", () => {
  const audioCommands = [];
  const never = new Promise(() => {});
  class Context {
    constructor() { this.state = "suspended"; }
    suspend() { audioCommands.push("suspend"); return never; }
    resume() { audioCommands.push("resume"); return never; }
  }
  class Engine {
    static getMissingFeatures() { return []; }
    init() { return never; }
    preloadFile() { return never; }
  }
  function target() {
    const listeners = {};
    return {
      dataset: {},
      addEventListener(name, handle) { listeners[name] = handle; },
      fire(name) { listeners[name]?.(); },
    };
  }
  const document = target();
  document.hidden = false;
  document.body = {};
  document.head = {};
  const elements = new Map();
  document.getElementById = (id) => {
    if (!elements.has(id)) elements.set(id, target());
    return elements.get(id);
  };
  const window = { AudioContext: Context, document, navigator: {}, location: { href: "https://test.example/" } };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../web/boot.js"), "utf8"), {
    window, document, URL, Engine,
    Image: class {},
    MutationObserver: class { observe() {} },
    MagicStoreWheel: { install() {} },
  });
  window.MagicStoreBoot.start({ executable: "index", fileSizes: {} }, {}, false, "");
  const engineContext = new window.AudioContext();
  assert.deepEqual(audioCommands, ["suspend"]);

  document.hidden = true;
  document.fire("visibilitychange");
  assert.deepEqual(audioCommands, ["suspend"]);
  document.getElementById("open-door").fire("click");
  assert.deepEqual(audioCommands, ["suspend", "suspend"]);

  document.hidden = false;
  document.fire("visibilitychange");
  document.fire("fullscreenchange");
  document.fire("resize");
  document.hidden = true;
  document.fire("visibilitychange");
  document.hidden = false;
  document.fire("visibilitychange");
  assert.deepEqual(audioCommands, ["suspend", "suspend", "resume", "suspend", "resume"]);
  assert.equal(window.magicStoreAudioState(), engineContext.state);
});
