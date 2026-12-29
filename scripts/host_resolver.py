#!/usr/bin/env python3
"""Minimal localhost TCP DNS resolver for gai_shim.dylib inside apfelkern."""
import socket, socketserver, time

BIND = ("127.0.0.1", 18053)
CACHE = {}

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            host = self.rfile.readline(512).decode("utf-8", "ignore").strip()
            if not host or len(host) > 255:
                return
            now = time.time()
            ent = CACHE.get(host)
            if ent and now - ent[1] < 120:
                ip = ent[0]
            else:
                infos = socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM)
                ip = infos[0][4][0]
                CACHE[host] = (ip, now)
            ts = time.strftime("%H:%M:%S")
            print(f"[{ts}] {host} -> {ip}", flush=True)
            self.wfile.write((ip + "\n").encode("ascii"))
        except Exception as e:
            ts = time.strftime("%H:%M:%S")
            print(f"[{ts}] ERR {e}", flush=True)
            self.wfile.write(b"\n")

class ThreadedTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True

if __name__ == "__main__":
    with ThreadedTCPServer(BIND, Handler) as srv:
        print(f"host_resolver listening on {BIND[0]}:{BIND[1]}", flush=True)
        srv.serve_forever()
