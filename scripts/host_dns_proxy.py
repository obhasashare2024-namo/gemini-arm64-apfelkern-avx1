#!/usr/bin/env python3
"""Minimal localhost HTTP/HTTPS CONNECT proxy with request logging."""
import select, socket, socketserver, time

BIND = ("127.0.0.1", 18080)

def log(msg):
    ts = time.strftime("%H:%M:%S"); print(f"[{ts}] {msg}", flush=True)

def pipe(a, b):
    try:
        while True:
            r, _, _ = select.select([a, b], [], [], 120)
            if not r:
                break
            for s in r:
                data = s.recv(65536)
                if not data:
                    return
                (b if s is a else a).sendall(data)
    except OSError:
        pass

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            line = self.rfile.readline(65536).decode("latin1").strip()
            if not line:
                return
            parts = line.split()
            if len(parts) < 3:
                return
            method, target, ver = parts[0], parts[1], parts[2]
            headers = []
            while True:
                h = self.rfile.readline(65536)
                if not h or h in (b"\r\n", b"\n"):
                    break
                headers.append(h)
            if method.upper() == "CONNECT":
                host, port = target.rsplit(":", 1)
                port = int(port)
                log(f"CONNECT {host}:{port}")
                upstream = socket.create_connection((host, port), timeout=15)
                self.connection.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                pipe(self.connection, upstream)
                upstream.close()
            else:
                from urllib.parse import urlsplit
                u = urlsplit(target)
                host = u.hostname
                port = u.port or 80
                path = u.path or "/"
                if u.query:
                    path += "?" + u.query
                log(f"{method} {host}:{port}{path[:60]}")
                upstream = socket.create_connection((host, port), timeout=15)
                req = f"{method} {path} {ver}\r\n".encode("latin1")
                upstream.sendall(req + b"".join(headers) + b"\r\n")
                pipe(self.connection, upstream)
                upstream.close()
        except Exception as e:
            log(f"ERR {e}")
            try:
                self.connection.sendall(f"HTTP/1.1 502 Bad Gateway\r\n\r\n{e}".encode("latin1", "replace"))
            except OSError:
                pass

class ThreadedTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True

if __name__ == "__main__":
    with ThreadedTCPServer(BIND, Handler) as srv:
        log(f"listening on {BIND[0]}:{BIND[1]}")
        srv.serve_forever()
