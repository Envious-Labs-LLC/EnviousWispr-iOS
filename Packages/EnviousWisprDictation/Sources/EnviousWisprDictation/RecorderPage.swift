/// The page that records inside a web view, the only place iOS lets a keyboard use the
/// microphone. Every message names the recording ("take") it belongs to, so late replies
/// from an abandoned start cannot be mistaken for the current one.
enum RecorderPage {
  static let handler = "recorder"
  static let origin = "https://recorder.enviouswispr.local/"
  /// Seconds without a sign of life from the keyboard before the page turns the mic off.
  static let silenceLimit = 3

  static let html = """
    <!doctype html><meta charset="utf-8"><script>
    "use strict";
    let wanted = 0;       // the take that may hold the microphone; 0 for none
    let live = null;      // the take that does hold it
    let lastSign = 0;     // when the keyboard last proved it is running
    const limit = \(silenceLimit) * 1000;

    const tell = (take, kind, more) =>
      webkit.messageHandlers.\(handler).postMessage({ take, kind, ...more });
    const release = (stream, context) => {
      if (stream) stream.getTracks().forEach((track) => track.stop());
      if (context && context.state !== "closed") context.close().catch(() => {});
    };

    function encode(samples) {
      const pcm = new DataView(new ArrayBuffer(samples.length * 2));
      let level = 0;
      for (let i = 0; i < samples.length; i++) {
        const value = Math.max(-1, Math.min(1, samples[i]));
        level = Math.max(level, Math.abs(value));
        pcm.setInt16(i * 2, Math.round(value * 32767), true);
      }
      let text = "";
      for (const byte of new Uint8Array(pcm.buffer)) text += String.fromCharCode(byte);
      return { pcm: btoa(text), level };
    }

    async function begin(take) {
      wanted = take;
      alive();
      let stream = null, context = null;
      try {
        stream = await navigator.mediaDevices.getUserMedia({ audio: {
          channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: false
        } });
        if (wanted !== take) return release(stream, context);
        try { context = new AudioContext({ sampleRate: 16000 }); }
        catch { context = new AudioContext(); }
        await context.resume();
        if (wanted !== take) return release(stream, context);

        const source = context.createMediaStreamSource(stream);
        const tap = context.createScriptProcessor(context.sampleRate > 24000 ? 4096 : 1024, 1, 1);
        const own = { take, stream, context, source, tap, troubleSince: 0, lastPiece: null };
        tap.onaudioprocess = (event) => {
          if (live !== own) return;
          tell(take, "audio", { rate: context.sampleRate, ...encode(event.inputBuffer.getChannelData(0)) });
          if (own.lastPiece) own.lastPiece();
        };
        live = own;
        source.connect(tap);
        tap.connect(context.destination);
      } catch (error) {
        release(stream, context);
        if (wanted !== take) return;
        wanted = 0;
        tell(take, "failed", { reason: String(error && error.name || error) });
      }
    }

    // The tap hands audio over in blocks, so a stop waits for the block being filled:
    // it holds the end of the last word.
    async function end(take, kind) {
      if (wanted !== take) return;
      wanted = 0;
      const own = live;
      if (own && own.take === take) {
        if (kind === "stopped" && own.context.state === "running") {
          await new Promise((done) => { own.lastPiece = done; setTimeout(done, 300); });
        }
        if (live === own) live = null;
        own.source.disconnect();
        own.tap.disconnect();
        release(own.stream, own.context);
      }
      tell(take, kind);
    }

    // Tells nobody: only for a recording the keyboard itself gave up.
    function drop() {
      wanted = 0;
      if (live) release(live.stream, live.context);
      live = null;
    }

    function alive() { lastSign = Date.now(); }

    setInterval(() => {
      if (!wanted) return;
      if (Date.now() - lastSign > limit) return end(wanted, "interrupted");
      if (!live || live.take !== wanted) return;
      const track = live.stream.getAudioTracks()[0];
      if (!track || track.readyState === "ended") return end(live.take, "interrupted");
      const healthy = !track.muted && live.context.state === "running";
      if (healthy) { live.troubleSince = 0; return; }
      live.troubleSince = live.troubleSince || Date.now();
      if (live.context.state !== "running") live.context.resume().catch(() => {});
      if (Date.now() - live.troubleSince > 3000) end(live.take, "interrupted");
    }, 250);

    tell(0, "ready", { able: !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia)
      && typeof AudioContext !== "undefined" });
    </script>
    """
}
