"""Offline APK Signature Scheme v2 (Android 7+). Only public data goes to CI.

https://source.android.com/docs/security/features/apksigning/v2
Always run apksigner verify on the resulting APK before publication.
"""
import base64
import hashlib
import json
from pathlib import Path
import ssl
import struct
import sys

CERT = ssl.PEM_cert_to_DER_cert(Path(__file__).with_name("android-release.pem").read_text())
PIN = hashlib.sha256(CERT).hexdigest()
ALG = struct.pack("<I", 0x0103)  # RSA PKCS#1 v1.5 with SHA-256
MAGIC = b"APK Sig Block 42"


def lp(data):
    return struct.pack("<I", len(data)) + data


def parts(apk):
    end = apk.rfind(b"PK\x05\x06")
    if end < 32 or end + 22 + struct.unpack_from("<H", apk, end + 20)[0] != len(apk):
        raise ValueError("Invalid ZIP footer")
    central = struct.unpack_from("<I", apk, end + 16)[0]
    if apk[central-16:central] != MAGIC or apk[central:central+4] != b"PK\x01\x02":
        raise ValueError("APK must have a staging signature")
    size = struct.unpack_from("<Q", apk, central-24)[0]
    start = central - size - 8
    if start <= 0 or struct.unpack_from("<Q", apk, start)[0] != size:
        raise ValueError("Invalid APK signing block")
    return apk[:start], apk[central:end], apk[end:]


def footer(data, offset):
    return data[:16] + struct.pack("<I", offset) + data[20:]


def digest(prefix, central, end):
    chunks = []
    for section in (prefix, central, footer(end, len(prefix))):
        for i in range(0, len(section), 1048576):
            chunk = section[i:i+1048576]
            chunks.append(hashlib.sha256(b"\xa5" + lp(chunk)).digest())
    return hashlib.sha256(b"\x5a" + struct.pack("<I", len(chunks)) + b"".join(chunks)).digest()


def signed_data(value):
    if len(value) != 32:
        raise ValueError("Expected SHA-256")
    return lp(lp(ALG + lp(value))) + lp(lp(CERT)) + lp(b"")


def sign(requests, private):
    from cryptography.hazmat.primitives import hashes, serialization as ser
    from cryptography.hazmat.primitives.asymmetric import padding
    from cryptography.hazmat.primitives.serialization.pkcs12 import load_key_and_certificates
    key, cert, _ = load_key_and_certificates((private / "release.p12").read_bytes(),
                                             (private / "password.txt").read_bytes().strip())
    if cert.public_bytes(ser.Encoding.DER) != CERT:
        raise ValueError("Release certificate mismatch")
    signatures = {}
    for filename, value in requests.items():
        sig = key.sign(signed_data(bytes.fromhex(value)), padding.PKCS1v15(), hashes.SHA256())
        signatures[filename] = base64.b64encode(sig).decode()
    return signatures


def attach(path, signature):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization as ser
    from cryptography.hazmat.primitives.asymmetric import padding
    prefix, central, end = parts(path.read_bytes())
    data = signed_data(digest(prefix, central, end))
    public = x509.load_der_x509_certificate(CERT).public_key()
    public.verify(signature, data, padding.PKCS1v15(), hashes.SHA256())
    spki = public.public_bytes(ser.Encoding.DER, ser.PublicFormat.SubjectPublicKeyInfo)
    signer = lp(data) + lp(lp(ALG + lp(signature))) + lp(spki)
    value = lp(lp(signer))
    pair = struct.pack("<QI", 4 + len(value), 0x7109871a) + value
    zeros = bytes((-len(pair) - 44) % 4096)
    pair += struct.pack("<QI", 4 + len(zeros), 0x42726577) + zeros
    size = struct.pack("<Q", len(pair) + 24)
    block = size + pair + size + MAGIC
    path.write_bytes(prefix + block + central + footer(end, len(prefix) + len(block)))


if __name__ == "__main__":
    action, folder, *args = sys.argv[1:]
    if action == "sign":
        print(json.dumps(sign(json.loads(Path(args[0]).read_text()), Path(folder))))
    else:
        apks = sorted(Path(folder).glob("DoomVpn-*.apk"))
        if len(apks) != 3:
            raise ValueError("Expected three staged APKs")
        if action == "request":
            print("::notice title=APK digests::" + json.dumps({
                path.name: digest(*parts(path.read_bytes())).hex() for path in apks}))
        elif action == "attach":
            signatures = json.load(sys.stdin)
            for apk in apks:
                attach(apk, base64.b64decode(signatures[apk.name], validate=True))
            print(PIN)
        else:
            raise ValueError("Unknown operation")
