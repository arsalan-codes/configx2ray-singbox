#!/usr/bin/env python3
"""Minimal DNS responder used as a lab trap and resolver.

It answers every A query with a fixed address and logs the query name to the
file given on the command line. It is deliberately tiny: the point is to prove
that DNS traffic reaches the resolver through the tunnel, not to be a product
resolver.
"""

import argparse
import datetime
import socket
import struct
import sys


def parse_question(data: bytes):
    if len(data) < 12:
        return None
    qdcount = struct.unpack("!H", data[4:6])[0]
    if qdcount < 1:
        return None
    offset = 12
    labels = []
    while offset < len(data):
        length = data[offset]
        offset += 1
        if length == 0:
            break
        if length & 0xC0:
            return None
        labels.append(data[offset : offset + length].decode("ascii", "replace"))
        offset += length
    if offset + 4 > len(data):
        return None
    qtype, qclass = struct.unpack("!HH", data[offset : offset + 4])
    return ".".join(labels), qtype, qclass, offset + 4


def build_answer(query: bytes, question_end: int, answer_ip: str) -> bytes:
    header = bytearray(query[:12])
    header[2] = 0x81  # response, recursion desired
    header[3] = 0x80  # recursion available, no error
    header[6:8] = struct.pack("!H", 1)  # one answer
    header[8:10] = b"\x00\x00"
    header[10:12] = b"\x00\x00"
    answer = (
        b"\xc0\x0c"  # pointer to the question name
        + struct.pack("!HHIH", 1, 1, 30, 4)
        + socket.inet_aton(answer_ip)
    )
    return bytes(header) + query[12:question_end] + answer


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", default="10.202.0.53")
    parser.add_argument("--port", type=int, default=53)
    parser.add_argument("--answer", default="10.202.0.2")
    parser.add_argument("--log", required=True)
    args = parser.parse_args()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind((args.bind, args.port))

    with open(args.log, "a", encoding="utf-8") as log:
        log.write(f"# dns trap listening on {args.bind}:{args.port}\n")
        log.flush()
        while True:
            data, peer = sock.recvfrom(2048)
            question = parse_question(data)
            stamp = datetime.datetime.now(datetime.timezone.utc).isoformat()
            if question is None:
                log.write(f"{stamp} {peer[0]} malformed\n")
                log.flush()
                continue
            name, qtype, _qclass, end = question
            log.write(f"{stamp} {peer[0]} {name} type={qtype}\n")
            log.flush()
            if qtype == 1 and end <= len(data):
                sock.sendto(build_answer(data, end, args.answer), peer)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
