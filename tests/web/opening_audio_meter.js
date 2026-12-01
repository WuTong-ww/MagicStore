/* A silent branch measures each destination input at audio render cadence. */
class OpeningAudioMeter extends AudioWorkletProcessor {
  constructor() {
    super();
    this.blocks = [];
  }

  process(inputs, outputs) {
    const [shell, godot, sfx] = inputs;
    const frames = outputs[0][0].length;
    const channels = Math.max(shell.length, godot.length, sfx.length, 1);
    let shellPower = 0;
    let godotPower = 0;
    let sfxPower = 0;
    let mixedPower = 0;
    // The A/B fixture gives the shop track a known frequency. A matched
    // projection identifies BGM in the baseline Godot stream mixed with SFX.
    if (this.reference?.length !== frames) {
      this.reference = Array.from({length: frames}, (_, i) => {
        const angle = 2 * Math.PI * 331 * i / sampleRate;
        return [Math.cos(angle), Math.sin(angle)];
      });
    }
    let shopCorrelated = 0;
    for (let channel = 0; channel < channels; channel++) {
      const shellSamples = shell[shell.length === 1 ? 0 : channel];
      const godotSamples = godot[godot.length === 1 ? 0 : channel];
      const effects = sfx[sfx.length === 1 ? 0 : channel];
      let cosine = 0;
      let sine = 0;
      for (let index = 0; index < frames; index++) {
        const a = shellSamples?.[index] ?? 0;
        const b = godotSamples?.[index] ?? 0;
        shellPower += a * a;
        godotPower += b * b;
        cosine += b * this.reference[index][0];
        sine += b * this.reference[index][1];
        const effect = effects?.[index] ?? 0;
        sfxPower += effect * effect;
        mixedPower += (a + b + effect) ** 2;
      }
      shopCorrelated += cosine * cosine + sine * sine;
    }
    const sampleCount = frames * channels;
    this.blocks.push([
      currentFrame,
      frames,
      Math.sqrt(shellPower / sampleCount),
      Math.sqrt(godotPower / sampleCount),
      Math.sqrt(mixedPower / sampleCount),
      Math.sqrt(2 * shopCorrelated / channels) / frames,
      Math.sqrt(sfxPower / sampleCount),
    ]);
    if (this.blocks.length === 8) {
      this.port.postMessage(this.blocks);
      this.blocks = [];
    }
    return true;
  }
}
registerProcessor("opening-audio-meter", OpeningAudioMeter);
