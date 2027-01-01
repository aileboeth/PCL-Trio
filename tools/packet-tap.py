"""Passes a local offline-mode Minecraft connection on and saves the plugin messages whose channel has a prefix.
   python packet-tap.py LISTEN_PORT SERVER_PORT PREFIX OUTDIR"""
import socket, sys, threading, zlib
from pathlib import Path
listen, server, prefix, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3].encode(), Path(sys.argv[4]); out.mkdir(parents=True, exist_ok=True)
count = [0]
def varint(b, i):
    v = s = 0
    while True:
        if i >= len(b): raise IndexError
        x = b[i]; i += 1; v |= (x & 127) << s; s += 7
        if x < 128: return v, i
def pump(a, z, way):
    buf = b""
    try:
        while data := a.recv(65536):
            z.sendall(data); buf += data
            while True:
                try: n, i = varint(buf, 0)
                except IndexError: break
                if len(buf) < i + n: break
                body, buf = buf[i:i + n], buf[i + n:]
                try:
                    size, j = varint(body, 0); raw = zlib.decompress(body[j:]) if size and body[j:j + 1] == b"\x78" else body
                except Exception: raw = body
                at = raw.find(prefix, 0, 12)
                if at > 0:
                    k = raw[at - 1]; channel = raw[at:at + k].decode("ascii", "replace"); count[0] += 1
                    (out / f"{count[0]:03d}-{way}-{channel.replace(':', '_')}.bin").write_bytes(raw[at + k:])
    except OSError: pass
    finally:
        for s in (a, z):
            try: s.shutdown(socket.SHUT_RDWR)
            except OSError: pass
s = socket.create_server(("127.0.0.1", listen)); print("listening", flush=True)
while True:
    c, _ = s.accept(); r = socket.create_connection(("127.0.0.1", server))
    threading.Thread(target=pump, args=(c, r, "up"), daemon=True).start(); threading.Thread(target=pump, args=(r, c, "down"), daemon=True).start()