import math
import struct

SAMPLE_RATE = 24000


def _tone(freq, ms, volume=0.22):
    total_samples = int(SAMPLE_RATE * ms / 1000)
    fade_samples = min(int(SAMPLE_RATE * 0.015), total_samples // 2)
    buf = bytearray()
    for i in range(total_samples):
        env = 1.0
        if fade_samples > 0 and i < fade_samples:
            env = i / fade_samples
        elif fade_samples > 0 and i >= total_samples - fade_samples:
            env = (total_samples - 1 - i) / fade_samples
        val = int(32767 * volume * env * math.sin(2 * math.pi * freq * i / SAMPLE_RATE))
        buf.extend(struct.pack("<h", val))
    return bytes(buf)


def _silence(ms):
    return b"\x00\x00" * int(SAMPLE_RATE * ms / 1000)


EARCONS = {
    "enter_ai": _tone(523.25, 90) + _tone(659.25, 90),
    "exit_ai": _tone(659.25, 90) + _tone(523.25, 90),
    "listening_saved": _tone(880.0, 150),
    "blocker_searching": _tone(329.63, 100) + _silence(20) + _tone(392.0, 100),
}


def get_earcon_pcm(name):
    return EARCONS.get(name, b"")
