"""Only for a clean, disposable macOS CI account. No CUPS queues are changed."""
import array
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import tempfile

assert os.environ.get("GITHUB_ACTIONS") == "true"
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
        # Imitate the queue closing immediately, including cold activation.
        with socket.create_connection(("127.0.0.1",49371)) as peer:
            port = peer.getsockname()[1]
            peer.sendall(b"cold")
        with ui.accept()[0] as control:
            control.settimeout(5)
            msg, ancillary, flags, addr = control.recvmsg(1, socket.CMSG_SPACE(4))
            assert msg == b"P" and ancillary[0][:2] == (socket.SOL_SOCKET,socket.SCM_RIGHTS)
            with socket.socket(fileno=array.array("i",ancillary[0][2])[0]) as job:
                print(job.getsockname(),job.getpeername(),port,flush=True)
                assert job.getpeername()[1] == port
                control.sendall(b"A")
                job.settimeout(5)
                data = job.recv(4, socket.MSG_WAITALL)
                assert data == b"cold", repr(data)
        print("Cold launch and descriptor transfer passed")
    finally:
        subprocess.run(["launchctl", "bootout", domain+"/"+label], check=True)
        channel.unlink(missing_ok=True)
