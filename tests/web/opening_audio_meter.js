/* A silent branch measures each destination input at audio render cadence. */
class OpeningAudioMeter extends AudioWorkletProcessor {
  constructor() {
    super();
    this.blocks = [];
  }

  process(inputs, outputs) {
    const [shell, godot] = inputs;
    const frames = outputs[0][0].length;
    const channels = Math.max(shell.length, godot.length, 1);
    let shellPower = 0;
    let godotPower = 0;
    let mixedPower = 0;
    for (let channel = 0; channel < channels; channel++) {
      const shellSamples = shell[shell.length === 1 ? 0 : channel];
      const godotSamples = godot[godot.length === 1 ? 0 : channel];
      for (let index = 0; index < frames; index++) {
        const a = shellSamples?.[index] ?? 0;
        const b = godotSamples?.[index] ?? 0;
        shellPower += a * a;
        godotPower += b * b;
        mixedPower += (a + b) ** 2;
      }
    }
    const sampleCount = frames * channels;
    this.blocks.push([
      currentFrame,
      frames,
      Math.sqrt(shellPower / sampleCount),
      Math.sqrt(godotPower / sampleCount),
      Math.sqrt(mixedPower / sampleCount),
    ]);
    if (this.blocks.length === 8) {
      this.port.postMessage(this.blocks);
      this.blocks = [];
    }
    return true;
  }
}
registerProcessor("opening-audio-meter", OpeningAudioMeter);
