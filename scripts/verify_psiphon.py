"""Verify the public Psiphon list without dialing servers or logging entries."""
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import urllib.request
import zlib

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "app/assets/psiphon/defaults.json"


def verify_list(config):
    key = config["RemoteServerListSignaturePublicKey"].encode()
    for source in config["RemoteServerListURLs"]:
        url = base64.b64decode(source["URL"], validate=True).decode()
        if not url.startswith("https://s3.amazonaws.com/"):
            raise ValueError("Unexpected server list host")
        try:
            with urllib.request.urlopen(url, timeout=30) as stream:
                data = stream.read(8 * 1024 * 1024)
        except OSError as error:
            print(f"::warning::Psiphon list unavailable ({error})")
            continue
        envelope = json.loads(zlib.decompress(data))
        payload = envelope["data"].encode()
        digest = base64.b64decode(envelope["signingPublicKeyDigest"], validate=True)
        if not payload.strip() or digest != hashlib.sha256(key).digest():
            raise ValueError("Invalid Psiphon list or key digest")
        with tempfile.TemporaryDirectory() as folder:
            public = Path(folder, "key.der")
            signature = Path(folder, "list.sig")
            public.write_bytes(base64.b64decode(key, validate=True))
            signature.write_bytes(base64.b64decode(envelope["signature"], validate=True))
            subprocess.run(["openssl", "dgst", "-sha256", "-keyform", "DER", "-verify",
                            str(public), "-signature", str(signature)], input=payload, check=True)
        print(f"Verified {len(payload.splitlines())} signed entries")
        return payload
    raise RuntimeError("Could not retrieve a public Psiphon list")


if __name__ == "__main__":
    entries = verify_list(json.loads(CONFIG.read_text()))
    if "--stage" in sys.argv:
        CONFIG.with_name("entries.txt").write_bytes(entries)
