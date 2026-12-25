"""Plays quiet room noise into a running Android emulator's microphone, until stopped.

    pip install grpcio grpcio-tools
    emulator -avd ... -grpc 8554
    python emulator_microphone.py 8554

Without it an emulator's microphone delivers perfect silence, which Lullacast rightly treats as a dead
microphone. The emulator's own way of using the computer's microphone needs real sound hardware.
"""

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


def main() -> None:
    messages, service = interface()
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
        with grpc.insecure_channel(f"localhost:{sys.argv[1]}") as channel:
            try:
                service.EmulatorControllerStub(channel).injectAudio(noise())
            except grpc.RpcError as e:
                print(f"microphone: {e.code().name} {e.details()}", flush=True)
        time.sleep(1)


if __name__ == "__main__":
    main()
