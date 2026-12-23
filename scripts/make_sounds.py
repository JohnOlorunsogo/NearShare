#!/usr/bin/env python3
"""Generates the app's alert sounds. Run it again after changing a tune."""

import math
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "app"
RATE = 44100

# (start in seconds, pitch in Hz, length in seconds, loudness)
TUNES = {
    # Two rising notes: somebody wants something.
    "incoming": [(0.0, 659.26, 0.45, 0.8), (0.13, 987.77, 0.75, 1.0)],
    # A bright major chord, rolled upwards: done.
    "complete": [
        (0.0, 523.25, 0.5, 0.7),
        (0.08, 659.26, 0.5, 0.75),
        (0.16, 783.99, 0.6, 0.8),
        (0.24, 1046.5, 0.95, 1.0),
    ],
    # Two soft falling notes: something went wrong.
    "failed": [(0.0, 392.0, 0.4, 0.9), (0.17, 311.13, 0.65, 0.9)],
}


def bell(t: float, pitch: float, length: float) -> float:
    if t < 0 or t > length:
        return 0.0
    attack = min(t / 0.006, 1.0)
    release = min((length - t) / 0.03, 1.0)
    tone = sum(
        level * math.sin(2 * math.pi * pitch * multiple * t) * math.exp(-decay * t)
        for multiple, level, decay in ((1, 1.0, 6), (2, 0.28, 10), (3.01, 0.1, 18))
    )
    return attack * release * tone


for name, notes in TUNES.items():
    total = max(start + length for start, _, length, _ in notes)
    samples = [
        sum(v * bell(i / RATE - s, p, n) for s, p, n, v in notes)
        for i in range(int(total * RATE))
    ]
    scale = 0.55 * 32767 / max(map(abs, samples))
    data = b"".join(struct.pack("<h", int(x * scale)) for x in samples)
    for folder in ("assets/sounds", "android/app/src/main/res/raw"):
        path = ROOT / folder / f"{name}.wav"
        path.parent.mkdir(parents=True, exist_ok=True)
        with wave.open(str(path), "wb") as out:
            out.setparams((1, 2, RATE, 0, "NONE", ""))
            out.writeframes(data)
