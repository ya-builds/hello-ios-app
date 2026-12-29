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
# Breathy partials for the cuckoo, odd harmonics for the
# electronic beep, a low bell for the grandfather clock.
cuckoo_partials = [(1, 1.0), (2.0, 0.18), (3.0, 0.05)]
electronic_partials = [(1, 1.0), (3.0, 0.30), (5.0, 0.12)]
clock_partials = [(1, 1.0), (2.02, 0.45), (2.74, 0.28), (3.76, 0.14)]

sounds = {
    # Silent: for the alarm presentation with 音なし.
    "announcement-silent.caf": ([], 1.0),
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
    # Long chime: the school chime phrase, first half
    # E C D G(low), second half G(low) D E C, slower
    # than `chime`.
    "announcement-long-chime.caf": (
        [tone(659.3, 0.0, 1.3, 0.85, soft_partials, 2.2),
         tone(523.3, 0.75, 1.3, 0.85, soft_partials, 2.2),
         tone(587.3, 1.50, 1.3, 0.85, soft_partials, 2.2),
         tone(392.0, 2.25, 1.8, 0.85, soft_partials, 1.7),
         tone(392.0, 3.35, 1.3, 0.85, soft_partials, 2.2),
         tone(587.3, 4.10, 1.3, 0.85, soft_partials, 2.2),
         tone(659.3, 4.85, 1.3, 0.85, soft_partials, 2.2),
         tone(523.3, 5.60, 2.2, 0.85, soft_partials, 1.4)], 8.0),
    # Cuckoo: a descending minor third, twice.
    "announcement-cuckoo.caf": (
        [tone(739.99, 0.0, 0.42, 0.9, cuckoo_partials, 5.0),
         tone(587.33, 0.34, 0.62, 0.9, cuckoo_partials, 4.2),
         tone(739.99, 1.05, 0.42, 0.9, cuckoo_partials, 5.0),
         tone(587.33, 1.39, 0.80, 0.9, cuckoo_partials, 3.6)], 2.4),
    # Xylophone: bright notes climbing up.
    "announcement-xylophone.caf": (
        [tone(523.25, 0.0, 0.7, 0.85, bell_partials, 6.0),
         tone(659.25, 0.18, 0.7, 0.85, bell_partials, 6.0),
         tone(783.99, 0.36, 0.7, 0.85, bell_partials, 6.0),
         tone(1046.5, 0.54, 1.1, 0.9, bell_partials, 4.5)], 1.9),
    # Piano: one soft chord left to ring.
    "announcement-piano.caf": (
        [tone(261.63, 0.0, 3.6, 0.75, soft_partials, 1.25),
         tone(329.63, 0.0, 3.6, 0.70, soft_partials, 1.35),
         tone(392.0, 0.0, 3.6, 0.70, soft_partials, 1.45),
         tone(523.25, 0.0, 3.6, 0.65, soft_partials, 1.55)], 4.0),
    # Electronic: two short beeps.
    "announcement-electronic.caf": (
        [tone(1567.98, 0.0, 0.16, 0.8, electronic_partials, 14.0),
         tone(1567.98, 0.26, 0.22, 0.8, electronic_partials, 11.0)], 0.7),
    # Beep: two very short high beeps, "pipi".
    "announcement-beep.caf": (
        [tone(2093.0, 0.0, 0.09, 0.8, electronic_partials, 22.0),
         tone(2093.0, 0.16, 0.11, 0.8, electronic_partials, 18.0)], 0.45),
    # Grandfather clock: two low strikes.
    "announcement-grandfather-clock.caf": (
        [tone(196.0, 0.0, 2.0, 0.95, clock_partials, 1.9),
         tone(196.0, 1.15, 2.6, 0.95, clock_partials, 1.55)], 4.0),
    # Music box: a short high melody.
    "announcement-music-box.caf": (
        [tone(1046.5, 0.0, 1.0, 0.8, bell_partials, 3.6),
         tone(1318.5, 0.32, 1.0, 0.8, bell_partials, 3.6),
         tone(1568.0, 0.64, 1.0, 0.8, bell_partials, 3.6),
         tone(1318.5, 0.96, 1.0, 0.8, bell_partials, 3.6),
         tone(1760.0, 1.28, 1.2, 0.8, bell_partials, 3.2),
         tone(1568.0, 1.72, 1.6, 0.8, bell_partials, 2.8)], 3.6),
    # Bird: quick chirps up and down.
    "announcement-bird.caf": (
        [tone(2637.0, 0.0, 0.14, 0.75, cuckoo_partials, 16.0),
         tone(3135.96, 0.11, 0.14, 0.75, cuckoo_partials, 16.0),
         tone(3520.0, 0.22, 0.16, 0.75, cuckoo_partials, 14.0),
         tone(3135.96, 0.42, 0.14, 0.75, cuckoo_partials, 16.0),
         tone(2637.0, 0.53, 0.14, 0.75, cuckoo_partials, 16.0),
         tone(3135.96, 0.72, 0.20, 0.75, cuckoo_partials, 12.0)], 1.2),
}

for name, (notes, total) in sounds.items():
    samples = render(notes, total)
    write_caf(OUT / name, samples)
    print(name, len(samples) / SR, "s")
