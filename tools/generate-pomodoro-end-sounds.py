# Synthesized Pomodoro phase-end sounds. Original tones
# generated from sine partials; no recordings, no
# third-party material. CAF (linear PCM) so the same file
# works as a notification sound, an AlarmKit sound and
# in-app playback. Each file is well under 30 seconds.
import math, os, struct, pathlib

SR = 44100
# The build sets ANNOUNCEMENT_SOUND_OUTPUT_DIR to the app
# bundle's resources folder, so the generated CAF files
# land in the bundle root where notification sounds,
# AlarmKit sounds and Bundle.main lookups find them, and
# no binary sound files are checked in. Running the
# script by hand writes to Sources/Sounds instead.
OUT = pathlib.Path(
    os.environ.get(
        "ANNOUNCEMENT_SOUND_OUTPUT_DIR",
        pathlib.Path(__file__).resolve().parent.parent
        / "Sources" / "Sounds"))

def tone(freq, start, dur, amp, partials, decay):
    """One struck tone: sine partials with exponential decay."""
    return (freq, start, dur, amp, partials, decay)

def render(notes, total):
    n = int(total * SR)
    samples = [0.0] * n
    for freq, start, dur, amp, partials, decay in notes:
        s0 = int(start * SR)
        count = int(dur * SR)
        for i in range(count):
            idx = s0 + i
            if idx >= n:
                break
            t = i / SR
            env = math.exp(-decay * t)
            # Short fade-in avoids a click at the strike.
            fade = min(1.0, t / 0.004)
            v = 0.0
            for mult, pamp in partials:
                v += pamp * math.sin(2 * math.pi * freq * mult * t)
            samples[idx] += amp * env * fade * v
    peak = max(0.001, max(abs(x) for x in samples))
    gain = 0.82 / peak
    return [max(-1.0, min(1.0, x * gain)) for x in samples]

def write_caf(path, samples):
    # Minimal CAF: caff header, desc chunk (float32? use
    # 16-bit linear PCM), data chunk.
    pcm = b"".join(struct.pack(">h", int(x * 32767)) for x in samples)
    desc = struct.pack(">d", float(SR)) + struct.pack(
        ">IIIIII", 0x6C70636D, 0, 2, 1, 1, 16)
    # lpcm flags: 0 = big-endian signed integer
    data = struct.pack(">I", 0) + pcm
    out = b"caff" + struct.pack(">HH", 1, 0)
    out += b"desc" + struct.pack(">q", len(desc)) + desc
    out += b"data" + struct.pack(">q", len(data)) + data
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(out)

bell_partials = [(1, 1.0), (2.0, 0.55), (2.74, 0.32), (3.76, 0.18), (5.4, 0.08)]
soft_partials = [(1, 1.0), (2.0, 0.25), (3.0, 0.08)]

sounds = {
    # Standard: one clear ding.
    "pomodoro-end-standard.caf": (
        [tone(1318.5, 0.0, 1.6, 0.9, bell_partials, 3.2)], 1.8),
    # Chime: two-tone school-style chime (E5 -> C5, twice).
    "pomodoro-end-chime.caf": (
        [tone(659.3, 0.0, 1.1, 0.85, soft_partials, 2.6),
         tone(523.3, 0.55, 1.4, 0.85, soft_partials, 2.2),
         tone(659.3, 1.35, 1.1, 0.85, soft_partials, 2.6),
         tone(523.3, 1.90, 1.8, 0.85, soft_partials, 1.9)], 3.8),
    # Bell: three strikes.
    "pomodoro-end-bell.caf": (
        [tone(1568.0, 0.0, 1.2, 0.9, bell_partials, 3.8),
         tone(1568.0, 0.45, 1.2, 0.9, bell_partials, 3.8),
         tone(1568.0, 0.90, 1.8, 0.9, bell_partials, 3.0)], 2.8),
    # Soft tone: gentle rising two notes.
    "pomodoro-end-soft.caf": (
        [tone(587.3, 0.0, 1.6, 0.8, soft_partials, 1.8),
         tone(880.0, 0.5, 2.0, 0.8, soft_partials, 1.5)], 2.6),
}

for name, (notes, total) in sounds.items():
    samples = render(notes, total)
    write_caf(OUT / name, samples)
    print(name, len(samples) / SR, "s")
