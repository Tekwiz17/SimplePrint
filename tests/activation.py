"""Only for a clean, disposable macOS CI account. No CUPS queues are changed."""
import array
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import tempfile
import time

assert os.environ.get("GITHUB_ACTIONS") == "true"
target = ("127.0.0.1", 49371)


def receive_job(ui, port, started, label):
    with ui.accept()[0] as control:
        control.settimeout(5)
        fd = array.array("i")
        msg, ancillary, flags, _ = control.recvmsg(1, socket.CMSG_SPACE(fd.itemsize))
        assert msg == b"P" and not flags & socket.MSG_CTRUNC
        assert len(ancillary) == 1 and ancillary[0][:2] == (socket.SOL_SOCKET, socket.SCM_RIGHTS)
        fd.frombytes(ancillary[0][2])
        assert len(fd) == 1
        job = socket.socket(fileno=fd[0])
        try:
            job.settimeout(5)
            assert job.getsockname() == target
            assert job.getpeername() == ("127.0.0.1", port)
            control.sendall(b"A")
            print(f"{label} connect to descriptor acknowledgement: {(time.monotonic()-started)*1000:.1f} ms", flush=True)
            return job
        except BaseException:
            job.close()
            raise


def check_stream(job, expected):
    # TCP can split even these tiny writes. Require exact bytes and EOF.
    data = bytearray()
    while len(data) <= len(expected):
        chunk = job.recv(len(expected) + 1 - len(data))
        if not chunk:
            break
        data.extend(chunk)
    assert data == expected, "Unexpected job length or contents"


domain = f"gui/{os.getuid()}"
label = "com.tekwiz17.SimplePrint.receiver-test"
binary = Path("SimplePrint.app/Contents/MacOS/SimplePrint").resolve()
folder = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
channel = Path(folder) / "SimplePrint.sock"
with tempfile.TemporaryDirectory() as root, socket.socket(socket.AF_UNIX) as ui:
    channel.unlink(missing_ok=True)
    ui.bind(str(channel))
    ui.listen()
    ui.settimeout(15)
    plist = Path(root) / (label + ".plist")
    plist.write_bytes(plistlib.dumps(dict(
        Label=label, ProgramArguments=[str(binary), "--socket-agent"],
        Sockets=dict(PrintReceiver=dict(SockType="stream", SockFamily="IPv4",
            SockNodeName="127.0.0.1", SockServiceName="49371")))))
    subprocess.run(["launchctl", "bootstrap", domain, str(plist)], check=True)
    try:
        # Imitate CUPS closing immediately, including cold activation.
        started = time.monotonic()
        with socket.create_connection(target, timeout=5) as peer:
            port = peer.getsockname()[1]
            peer.sendall(b"cold")
        with receive_job(ui, port, started, "cold") as job:
            check_stream(job, b"cold")
        print("Cold launch and descriptor transfer passed")

        # Keep one stream unfinished. The agent must hand off the next
        # descriptor before the first stream reaches EOF.
        started = time.monotonic()
        with socket.create_connection(target, timeout=5) as slow:
            slow.sendall(b"first-")
            with receive_job(ui, slow.getsockname()[1], started, "warm") as first:
                started = time.monotonic()
                with socket.create_connection(target, timeout=5) as fast:
                    port = fast.getsockname()[1]
                    fast.sendall(b"second")
                with receive_job(ui, port, started, "overlap") as second:
                    check_stream(second, b"second")
                slow.sendall(b"done")
                slow.shutdown(socket.SHUT_WR)
                check_stream(first, b"first-done")
        print("Overlapping descriptor transfers and independent EOF passed")
    finally:
        subprocess.run(["launchctl", "bootout", domain+"/"+label], check=True)
        channel.unlink(missing_ok=True)
