"""Browser output taps for the Web audio acceptance tests."""
from http.server import SimpleHTTPRequestHandler
from pathlib import Path

METER = "/__opening-audio-meter.js"

INSTALL = r"""
(() => {
  const key = window.AudioContext ? "AudioContext" : "webkitAudioContext";
  const Native = window[key];
  if (!Native) return;
  const q = window.bgmQA = {
    blocks: [], marks: [], starts: [], ramps: [], events: [], errors: [], nodes: new WeakMap(),
    mark(label) {
      const c = this.context;
      const stamp = {label, wall: performance.now(), time: c.currentTime, trusted: false};
      this.marks.push(stamp);
      return stamp;
    }
  };
  function trace(event, data = {}) {
    q.events.push({event, time: q.context?.currentTime ?? 0, wall: performance.now(), ...data});
  }
  let shell;
  Object.defineProperty(window, "MagicStoreOpeningMusic", {
    configurable: true, get: () => shell,
    set(factory) {
      shell = {...factory, create(...args) {
        const api = factory.create(...args);
        if (!api) return api;
        for (const method of ["play", "stop", "open"]) {
          const target = api[method];
          if (!target) continue;
          api[method] = (...parameters) => {
            const data = method === "play"
              ? { track: parameters[0], fadeIn: parameters[1], fadeOut: parameters[2] }
              : method === "stop" ? { fadeOut: parameters[0] } : { state: parameters[0]?.state };
            trace(method, data);
            return target(...parameters);
          };
        }
        return api;
      }};
    }
  });
  const nativeConnect = AudioNode.prototype.connect;
  const nativeDisconnect = AudioNode.prototype.disconnect;
  const taps = new WeakMap();
  const params = new WeakMap();
  const ramp = AudioParam.prototype.linearRampToValueAtTime;
  AudioParam.prototype.linearRampToValueAtTime = function(value, end) {
    const owner = params.get(this);
    if (owner) q.ramps.push({id: owner.id, value, end, now: owner.context.currentTime});
    return ramp.call(this, value, end);
  };
  window[key] = new Proxy(Native, {
    construct(target, args, ctor) {
      const c = Reflect.construct(target, args, ctor);
      q.context ??= c;
      c.addEventListener("statechange", () => trace("context", {state: c.state}));
      const destinations = new Map();
      taps.set(c, {destinations, meter: null});
      const gain = c.createGain;
      c.createGain = function() {
        const node = gain.call(c);
        // Keep the AudioParam wrapper alive with its live node. WebKit can
        // recreate an unreferenced wrapper before this voice later fades out.
        const metadata = {id: (q.nodeCount ?? 0) + 1, context: c, param: node.gain};
        q.nodeCount = metadata.id;
        q.nodes.set(node, metadata);
        params.set(metadata.param, metadata);
        return node;
      };
      const source = c.createBufferSource;
      c.createBufferSource = function() {
        const node = source.call(c);
        const metadata = {};
        q.nodes.set(node, metadata);
        const start = node.start;
        const stop = node.stop;
        node.stop = function(...args) {
          if (node.loop) trace("source_stop", {gain: metadata.output, when: args[0]});
          return stop.apply(node, args);
        };
        node.addEventListener("ended", () => {
          if (node.loop) trace("source_ended", {gain: metadata.output});
        });
        node.start = function(when = 0, offset = 0) {
          if (!node.loop || !node.buffer) return start.apply(node, arguments);
          // Shell voices loop through a shared gain. Godot UI sample voices
          // are one-shots, and Godot's fallback music uses the stream mixer.
          const fade = q.nodes.get(metadata.downstream);
          const output = fade?.downstream;
          const entry = taps.get(c);
          if (entry.destinations.get(output) === 2) {
            entry.destinations.set(output, 0);
            if (entry.meter) {
              nativeDisconnect.call(output, entry.meter, 0, 2);
              nativeConnect.call(output, entry.meter, 0, 0);
            }
          }
          const samples = node.buffer.getChannelData(0);
          // The 36-second test tracks have distinct frequencies.
          const n = Math.min(samples.length, node.buffer.sampleRate);
          let crossings = 0;
          for (let i = 1; i < n; ++i) {
            if (samples[i-1] <= 0 && samples[i] > 0 && Math.abs(samples[i+1] ?? 0) > 0.0002) ++crossings;
          }
          q.starts.push({
            time: c.currentTime, when, offset, loop: node.loop, gain: metadata.output,
            hertz: Math.round(crossings * node.buffer.sampleRate / n),
            duration: node.buffer.duration
          });
          return start.apply(node, arguments);
        };
        return node;
      };
      if (!c.audioWorklet) {
        q.errors.push("AudioWorklet unavailable");
        return c;
      }
      c.audioWorklet.addModule("/__opening-audio-meter.js").then(() => {
        const meter = new AudioWorkletNode(c, "opening-audio-meter", {
          numberOfInputs: 3, numberOfOutputs: 1, outputChannelCount: [1],
        });
        meter.port.onmessage = ({data}) => {
          const ts = c.getOutputTimestamp?.();
          for (const block of data) {
            const output = ts?.performanceTime > 0 && ts.contextTime > 0
              ? ts.performanceTime + (block[0] / c.sampleRate - ts.contextTime) * 1000 : null;
            q.blocks.push([...block, output]);
          }
        };
        nativeConnect.call(meter, c.destination);
        taps.get(c).meter = meter;
        for (const [node, input] of destinations) nativeConnect.call(node, meter, 0, input);
      }).catch(error => q.errors.push(String(error)));
      return c;
    }
  });
  AudioNode.prototype.connect = function(destination, ...args) {
    const result = nativeConnect.call(this, destination, ...args);
    const metadata = q.nodes.get(this);
    const next = q.nodes.get(destination);
    if (metadata && next) {
      metadata.output = next.id;
      metadata.downstream = destination;
    }
    const entry = taps.get(this.context);
    if (!entry || destination !== this.context.destination || entry.destinations.has(this)) return result;
    const input = this instanceof GainNode ? 2
      : (this instanceof AudioWorkletNode || this instanceof ScriptProcessorNode) ? 1 : -1;
    if (input < 0) return result;
    entry.destinations.set(this, input);
    if (entry.meter) nativeConnect.call(this, entry.meter, 0, input);
    return result;
  };
  document.addEventListener("pointerdown", event => {
    if (event.target.id !== "canvas" || !q.label || !event.isTrusted) return;
    const stamp = q.mark(q.label);
    stamp.trusted = true;
    q.label = null;
    let last = stamp.wall;
    const tick = (now) => {
      stamp.maxFrameGap = Math.max(stamp.maxFrameGap ?? 0, now - last);
      last = now;
      if (now < stamp.wall + 2000) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }, {capture: true});
})();
"""


class AudioHandler(SimpleHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_GET(self):
        if self.path != METER:
            return super().do_GET()
        source = Path(__file__).with_name("opening_audio_meter.js").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/javascript")
        self.send_header("Content-Length", str(len(source)))
        self.end_headers()
        self.wfile.write(source)
