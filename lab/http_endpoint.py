#!/usr/bin/env python3
"""Deterministic HTTP endpoint for the isolated lab.

`python -m http.server` calls `socket.getfqdn()` while binding, which blocks in
a namespace without DNS. This subclass binds directly and skips reverse lookup.
"""

import argparse
import functools
import http.server
import socketserver


class QuietHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = str(host)
        self.server_port = port


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", required=True)
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--directory", required=True)
    args = parser.parse_args()

    handler = functools.partial(
        http.server.SimpleHTTPRequestHandler, directory=args.directory
    )
    server = QuietHTTPServer((args.bind, args.port), handler)
    print(f"serving {args.directory} on {args.bind}:{args.port}", flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
