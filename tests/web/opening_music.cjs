const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const metadata = {
  file: "opening-music-test.bin", bytes: 6, track_id: "title",
  volume: 0.5, fade_in_seconds: 1, crossfade_seconds: 1.5, timeout_seconds: 120,
};

function harness(storedConfig) {
  let resolveRequest;
  const network = new Promise((resolve) => { resolveRequest = resolve; });
  const requests = [];
  const timers = new Map();
  let timerId = 0;
  const source = {
    connect() {},
    start(time) { this.started = time; },
    stop(time) { this.stopped = time; },
  };
  const gains = [];
  const context = {
    currentTime: 0,
    destination: {},
    createBufferSource: () => source,
    createGain() {
      const gain = {
        gain: {
          events: [],
          setValueAtTime(value, time) { this.events.push(["set", value, time]); },
          linearRampToValueAtTime(value, time) { this.events.push(["ramp", value, time]); },
        },
        connect() {},
      };
      gains.push(gain.gain.events);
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
    fetch(url, options) { requests.push([url.href, options.priority]); return network; },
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
  const outlet = window.MagicStoreOpeningMusic;
  return {
    outlet, source, context, gains, requests,
    release: (ok = true) => resolveRequest({
      ok,
      arrayBuffer: async () => Uint8Array.from([77, 83, 66, 49, 9 ^ 0xa5, 17 ^ 0xa5]).buffer,
    }),
    tick(time) {
      context.currentTime = time;
      for (const [id, timer] of timers) {
        if (timer.ms > 2000) continue;
        timers.delete(id);
        timer.fn();
        return;
      }
    },
  };
}

const flush = () => new Promise((resolve) => setImmediate(resolve));

test("a ready payload starts from the gesture and transfers the loop position once", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  const game = [];
  assert.equal(music.waitForTitle("title", (...args) => {
    game.push(args);
    music.acknowledgeHandoff();
  }), true);
  music.prefetch();
  h.release();
  await flush();
  assert.equal(h.context.decodeCalls, undefined);
  assert.deepEqual(h.requests, [["https://test.example/preview/opening-music-test.bin", "low"]]);
  music.open(h.context);
  assert.equal(h.context.decodeCalls, 1);
  await flush();
  assert.equal(h.source.loop, true);
  assert.deepEqual(h.gains[0], [["set", 0, 0], ["ramp", 1, 1]]);
  assert.deepEqual(h.gains[1], [["set", 0.5, 0]]);
  music.setVolume(0.5, true);
  assert.deepEqual(h.gains[1].at(-1), ["set", 0, 0]);
  h.tick(1.125);
  assert.deepEqual(game, [[1.125, 1.5]]);
  assert.deepEqual(h.gains[0].at(-1), ["ramp", 0, 2.625]);
  assert.equal(h.source.stopped, 2.625);
  assert.equal(music.waitForTitle("title", () => {}), false);
});

test("a slow response continues the same download and a missing asset releases Godot", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  music.prefetch();
  music.open(h.context);
  assert.equal(h.requests.length, 1);
  assert.equal(h.context.decodeCalls, undefined);
  h.release();
  await flush();
  assert.equal(h.context.decodeCalls, 1);

  const missing = harness();
  assert.equal(missing.outlet.create(null), null);
  const failed = missing.outlet.create(metadata);
  const game = [];
  failed.prefetch();
  failed.waitForTitle("title", (...args) => game.push(args));
  missing.release(false);
  await flush();
  assert.deepEqual(game, [[0, 0]]);
  assert.equal(failed.waitForTitle("title", () => {}), false);
});

test("leaving the title cancels a downloaded source and any deferred handoff", async () => {
  const h = harness();
  const music = h.outlet.create(metadata);
  const game = [];
  music.prefetch();
  music.open(h.context);
  music.waitForTitle("title", (...args) => game.push(args));
  h.release();
  await flush();
  h.context.currentTime = 0.4;
  music.dismiss();
  h.tick(2);
  assert.equal(h.source.stopped, 0.4);
  assert.deepEqual(game, []);
});


test("a saved mute applies before the first sound even while Godot is initializing", async () => {
  const h = harness("[audio]\nui=0.45\nmusic=0.0\n");
  const music = h.outlet.create({
    ...metadata, settings_file: "/userfs/Preview/presentation.cfg",
  }, "/userfs/Preview");
  music.restoreVolume();
  music.open(h.context);
  h.release();
  await flush();
  assert.deepEqual(h.gains[1], [["set", 0, 0]]);
  music.setVolume(0.25, false);
  assert.deepEqual(h.gains[1].at(-1), ["set", 0.25, 0]);
});
