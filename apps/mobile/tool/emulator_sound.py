"""Gives a running Android emulator a noisy room, and listens to its speaker.

    pip install grpcio grpcio-tools
    emulator -avd ... -grpc 8554
    python emulator_sound.py room 8554     # quiet noise into the microphone, until stopped
    python emulator_sound.py alarm 8554    # exits 0 if Lullacast's alarm is coming out of the speaker

Without the first, an emulator's microphone delivers perfect silence, which Lullacast rightly treats as
a dead microphone. The emulator's own way of using the computer's microphone needs sound hardware.

The second hears what a person would. Android's list of players can say that a sound has started when
none comes out, and the other way round.
"""

import math
import os
import random
import struct
import sys
import tempfile
import time
from pathlib import Path

import grpc
from grpc_tools import protoc

RATE = 16000
CHUNK = RATE // 50

# The two notes in assets/alarm.wav.
ALARM_NOTES = (880, 1175)
LISTEN_SECONDS = 4


def interface():
    """The Python side of the interface file that ships with the emulator."""
    folder = Path(os.environ["ANDROID_HOME"]) / "emulator" / "lib"
    out = tempfile.mkdtemp()
    google = Path(protoc.__file__).parent / "_proto"
    failed = protoc.main(
        ["", f"-I{folder}", f"-I{google}", f"--python_out={out}", f"--grpc_python_out={out}",
         str(folder / "emulator_controller.proto")]
    )
    if failed:
        sys.exit("The emulator's interface file could not be read.")
    sys.path.insert(0, out)
    import emulator_controller_pb2 as messages
    import emulator_controller_pb2_grpc as service

    return messages, service


def strength(samples, frequency: float) -> float:
    """How loud one note is, from 0 to 1 of full scale (the Goertzel algorithm)."""
    turn = 2 * math.cos(2 * math.pi * frequency / RATE)
    a = b = 0.0
    for x in samples:
        a, b = x + turn * a - b, a
    return 2 * math.sqrt(max(a * a + b * b - turn * a * b, 0)) / len(samples) / 32768


def loudest(samples) -> dict[int, float]:
    """The loudest moment of each alarm note, a tenth of a second at a time."""
    step = RATE // 10
    pieces = [samples[i : i + step] for i in range(0, len(samples) - step + 1, step)]
    return {f: max((strength(p, f) for p in pieces), default=0.0) for f in ALARM_NOTES}


def is_alarm(samples) -> bool:
    return all(level > 0.05 for level in loudest(samples).values())


def room(messages, service, port: str) -> None:
    chunks = [
        struct.pack(f"<{CHUNK}h", *(random.randint(-600, 600) for _ in range(CHUNK)))
        for _ in range(50)
    ]

    def noise():
        style = messages.AudioFormat(
            samplingRate=RATE,
            channels=messages.AudioFormat.Mono,
            format=messages.AudioFormat.AUD_FMT_S16,
        )
        while True:
            for chunk in chunks:
                yield messages.AudioPacket(format=style, audio=chunk)

    while True:
        with grpc.insecure_channel(f"localhost:{port}") as channel:
            try:
                service.EmulatorControllerStub(channel).injectAudio(noise())
            except grpc.RpcError as e:
                print(f"microphone: {e.code().name} {e.details()}", flush=True)
        time.sleep(1)


def listen(messages, service, port: str) -> list[int]:
    style = messages.AudioFormat(
        samplingRate=RATE,
        channels=messages.AudioFormat.Mono,
        format=messages.AudioFormat.AUD_FMT_S16,
    )
    heard = bytearray()
    with grpc.insecure_channel(f"localhost:{port}") as channel:
        try:
            stream = service.EmulatorControllerStub(channel).streamAudio(style, timeout=LISTEN_SECONDS)
            for packet in stream:
                heard += packet.audio
        except grpc.RpcError as e:
            # Running out of time is how listening ends. Anything else is a broken test.
            if e.code() != grpc.StatusCode.DEADLINE_EXCEEDED:
                raise
    return list(struct.unpack(f"<{len(heard) // 2}h", heard[: len(heard) // 2 * 2]))


def main() -> int:
    what, port = sys.argv[1:]
    messages, service = interface()
    if what == "room":
        room(messages, service, port)
    samples = listen(messages, service, port)
    levels = ", ".join(f"{f} Hz at {level:.3f}" for f, level in loudest(samples).items())
    print(f"    speaker: {len(samples) / RATE:.1f} s heard, {levels}", flush=True)
    return 0 if is_alarm(samples) else 1


if __name__ == "__main__":
    sys.exit(main())
