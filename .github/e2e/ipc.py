"""Ask the running AnySpace on this Mac for a setting over its own IPC socket.

usage: ipc.py <name> [value]   e.g. ipc.py temporary-password, ipc.py id
Framing is hbb_common's BytesCodec (a 1-4 byte little-endian header, length << 2 | size-1),
the message is the JSON of ipc::Data::Config.
"""
import json, os, socket, struct, sys

def frame(b):
    n = len(b)
    if n <= 0x3F:
        h = bytes([n << 2])
    elif n <= 0x3FFF:
        h = struct.pack("<H", (n << 2) | 1)
    elif n <= 0x3FFFFF:
        v = (n << 2) | 2
        h = bytes([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF])
    else:
        h = struct.pack("<I", (n << 2) | 3)
    return h + b

def recv_exact(s, n):
    out = b""
    while len(out) < n:
        chunk = s.recv(n - len(out))
        if not chunk:
            raise EOFError("closed")
        out += chunk
    return out

s = socket.socket(socket.AF_UNIX)
s.settimeout(5)
s.connect(f"/tmp/AnySpace-{os.getuid()}/ipc")
value = sys.argv[2] if len(sys.argv) > 2 else None
s.sendall(frame(json.dumps({"t": "Config", "c": [sys.argv[1], value]}).encode()))
for _ in range(5):
    head = recv_exact(s, 1)
    hl = (head[0] & 3) + 1
    if hl > 1:
        head += recv_exact(s, hl - 1)
    msg = json.loads(recv_exact(s, int.from_bytes(head, "little") >> 2))
    if msg.get("t") == "Config" and msg["c"][0] == sys.argv[1]:
        print(msg["c"][1] or "")
        break
