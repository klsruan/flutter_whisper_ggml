class WhisperMicrophone extends AudioWorkletProcessor {
  constructor() {
    super();
    this.buffer = new Float32Array(3200);
    this.length = 0;
    this.stopped = false;
    this.port.onmessage = ({ data }) => {
      if (data !== 'stop' || this.stopped) return;
      this.stopped = true;
      if (this.length) this.send(this.buffer.slice(0, this.length));
      this.port.postMessage(null);
    };
  }

  send(samples) {
    this.port.postMessage(samples, [samples.buffer]);
  }

  process(inputs) {
    if (this.stopped) return false;
    const channels = inputs[0];
    if (!channels.length) return true;
    for (let i = 0; i < channels[0].length; i++) {
      let sample = 0;
      for (const channel of channels) sample += channel[i];
      this.buffer[this.length++] = sample / channels.length;
      if (this.length === this.buffer.length) {
        this.send(this.buffer);
        this.buffer = new Float32Array(3200);
        this.length = 0;
      }
    }
    // Outputs stay silent to avoid feeding the microphone back to the speakers.
    return true;
  }
}

registerProcessor('whisper-microphone', WhisperMicrophone);
