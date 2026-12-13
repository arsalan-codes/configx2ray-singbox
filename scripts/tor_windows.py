"""Pin the official Windows Tor expert bundle independently of the app."""
import hashlib
from pathlib import Path
import subprocess
import tarfile

VERSION = "16.0.4"
SHA256 = "a604c095282582fb7a466a47c945715f0ea148cbe8bbfe71a070970c702dbbd9"
NAME = f"tor-expert-bundle-windows-x86_64-{VERSION}.tar.gz"


def fetch(destination):
    for base in ("https://archive.torproject.org/tor-package-archive", "https://dist.torproject.org"):
        url = f"{base}/torbrowser/{VERSION}/{NAME}"
        result = subprocess.run(["curl", "--max-time", "90", "-fsSL", url, "-o", str(destination)])
        if result.returncode == 0:
            with destination.open("rb") as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != SHA256:
                    raise ValueError("Tor bundle checksum mismatch")
            return
    raise RuntimeError("Tor bundle unavailable")


def files(archive):
    with tarfile.open(archive, "r:gz") as source:
        for entry in source:
            name = entry.name.removeprefix("./")
            if entry.isfile() and name.startswith(("tor/", "data/", "docs/")) and ".." not in name:
                yield name, source.extractfile(entry).read()


if __name__ == "__main__":
    import tempfile
    with tempfile.TemporaryDirectory() as temp:
        target = Path(temp, NAME)
        fetch(target)
        contents = dict(files(target))
        helpers = [name for name in contents if name.lower().endswith("lyrebird.exe")]
        if not helpers:
            raise ValueError("Missing Tor transports")
        print(f"::notice::Windows Tor transport {helpers[0]}")
        if not {"tor/tor.exe", "data/geoip", "data/geoip6"} <= contents.keys():
            raise ValueError("Incomplete Tor archive")
