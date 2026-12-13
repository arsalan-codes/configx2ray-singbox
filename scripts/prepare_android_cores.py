#!/usr/bin/env python3
"""Stage pinned Android core binaries and optional Psiphon provisioning."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import time
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "app/android/generated-cores"
XRAY_VERSION = "v26.11.9"
XRAY = {
    "arm64-v8a": (
        "Xray-android-arm64-v8a.zip",
        "edcefc25b9b3195b11e18624c8269a969d6aabc39c6298a9a5ab29de15d46f3b",
    ),
    "x86_64": (
        "Xray-android-amd64.zip",
        "48c266cdb9660dade968814e2f91d84e6aff534b7c3762ca3e385fb8aa475bd8",
    ),
}
TOR_VERSION = "0.4.9.18.1"
TOR_SHA256 = "85083f2e4dcffdda46849b10cda81cbfaf7e484fb0fad3c23b91ee5f7c9ab061"
PSIPHON_VERSION = "v2.0.44"
PSIPHON_SHA256 = "8718e629f19184a6d6f57d81399f2755af4be427eb7bd1f6812381a00c3e7abe"
AETHER_VERSION = "v2.5.0"
AETHER = {
    "arm64-v8a": (
        "aether-android-arm64.tar.gz",
        "24e5ada7cab528da4c876c6686c3b67f3500a70e4a146139f18a620800c12c5f",
    ),
    "armeabi-v7a": (
        "aether-android-armv7.tar.gz",
        "15b30531c8357da2181f693cd4d5cc99f17db03b1b8c0f1f3493b41e73ea4581",
    ),
    "x86_64": (
        "aether-android-x86_64.tar.gz",
        "5e821701ff77fb083f36101e3a7ed8417a38c407e204e5ff4b270c08221652df",
    ),
}


def verify(path, expected):
    with path.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != expected:
        raise ValueError(f"Checksum mismatch: {path.name}")
    return path


def download(directory, name, repo, tag, digest):
    path = directory / name
    if not path.exists():
        subprocess.run(
            [
                "gh",
                "release",
                "download",
                tag,
                "--repo",
                repo,
                "--pattern",
                name,
                "--dir",
                str(directory),
            ],
            check=True,
        )
    return verify(path, digest)


def fetch(url, destination, *, attempts=6, mirrors=()):
    """Downloads with retries, a User-Agent and mirror fallback.

    Maven Central answers 429 to bursts without a User-Agent, which failed a
    release build; a transient rate limit must not break packaging.
    """
    urls = [url, *mirrors]
    last = None
    for attempt in range(1, attempts + 1):
        for current in urls:
            try:
                subprocess.run(
                    [
                        "curl",
                        "--fail",
                        "--location",
                        "--silent",
                        "--show-error",
                        "--retry",
                        "2",
                        "--retry-delay",
                        "2",
                        "--user-agent",
                        "doomvpn-release/1.0",
                        current,
                        "--output",
                        str(destination),
                    ],
                    check=True,
                )
                if destination.is_file() and destination.stat().st_size > 0:
                    return destination
            except subprocess.CalledProcessError as error:
                last = error
        time.sleep(min(5 * attempt, 30))
    raise SystemExit(f"Could not download {url}: {last}")


def write(root, filename, data):
    path = root / filename
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def stage(destination, downloads, config, entries, *, include_psiphon=True):
    destination = destination.resolve()
    if destination.exists():
        raise ValueError(f"Use an empty output location: {destination}")
    if not include_psiphon and config:
        raise ValueError("Cannot supply configuration with --without-psiphon")
    if entries and not config:
        raise ValueError("--psiphon-entries requires --psiphon-config")
    provision = None
    if config:
        provision = json.loads(config.read_text(encoding="utf-8"))
        if not isinstance(provision, dict) or not all(
            provision.get(key) for key in ("PropagationChannelId", "SponsorId")
        ):
            raise ValueError(
                "Psiphon provisioning needs operator-supplied channel and sponsor IDs."
            )
        if not entries and not (
            provision.get("RemoteServerListURLs")
            and provision.get("RemoteServerListSignaturePublicKey")
        ):
            raise ValueError(
                "Provide server entries or a signed remote server list in the Psiphon config."
            )
        if entries and not entries.read_bytes().strip():
            raise ValueError("Psiphon server entries file is empty.")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent) as temp:
        staging = Path(temp) / "cores"
        staging.mkdir()
        cache = downloads or Path(temp)
        for abi, (archive_name, digest) in XRAY.items():
            path = download(cache, archive_name, "XTLS/Xray-core", XRAY_VERSION, digest)
            with ZipFile(path) as archive:
                write(staging, f"jni/{abi}/libdoom_xray.so", archive.read("xray"))
                if abi == "arm64-v8a":
                    for name in ("geoip.dat", "geosite.dat", "LICENSE"):
                        write(
                            staging,
                            f"assets/doom-cores/xray/{name}",
                            archive.read(name),
                        )
        tor = cache / "tor-android.aar"
        if not tor.exists():
            repo = (
                "https://repo.maven.apache.org/maven2/info/guardianproject/tor-android"
            )
            mirror = "https://repo1.maven.org/maven2/info/guardianproject/tor-android"
            google = (
                "https://maven-central.storage-download.googleapis.com/maven2"
                "/info/guardianproject/tor-android"
            )
            name = f"tor-android-{TOR_VERSION}.aar"
            fetch(
                f"{repo}/{TOR_VERSION}/{name}",
                tor,
                mirrors=(
                    f"{mirror}/{TOR_VERSION}/{name}",
                    f"{google}/{TOR_VERSION}/{name}",
                ),
            )
        shutil.copyfile(verify(tor, TOR_SHA256), staging / "tor-android.aar")

        # Aether is an executable, not a shared library. It is renamed to
        # lib*.so only so the Android installer extracts it into nativeLibraryDir
        # with the executable bit set, which is the one app-owned location the
        # platform still allows a process to exec from.
        for abi, (archive_name, digest) in AETHER.items():
            path = download(
                cache, archive_name, "CluvexStudio/Aether", AETHER_VERSION, digest
            )
            with tarfile.open(path) as archive:
                binary = archive.extractfile("aether")
                if binary is None:
                    raise ValueError(f"{archive_name} does not contain aether")
                write(staging, f"jni/{abi}/libdoom_aether.so", binary.read())
                if abi == "arm64-v8a":
                    for source, target in {
                        "LICENSES/aether-LICENSE.txt": "LICENSE.txt",
                        "LICENSES/THIRD-PARTY-NOTICES.txt": "THIRD-PARTY-NOTICES.txt",
                    }.items():
                        document = archive.extractfile(source)
                        if document is not None:
                            write(
                                staging,
                                f"assets/doom-cores/aether/{target}",
                                document.read(),
                            )

        if include_psiphon:
            path = download(
                cache,
                "Psiphon-Client-Library.zip",
                "Psiphon-Labs/psiphon-tunnel-core",
                PSIPHON_VERSION,
                PSIPHON_SHA256,
            )
            with ZipFile(path) as archive:
                for abi, source in {
                    "arm64-v8a": "arm64",
                    "armeabi-v7a": "arm7",
                }.items():
                    name = (
                        f"Psiphon-Client-Library/android/{source}/libpsiphontunnel.so"
                    )
                    write(staging, f"jni/{abi}/libpsiphontunnel.so", archive.read(name))
        if provision is not None:
            write(
                staging,
                "assets/doom-cores/psiphon/config.json",
                json.dumps(provision).encode(),
            )
            if entries:
                write(
                    staging,
                    "assets/doom-cores/psiphon/entries.txt",
                    entries.read_bytes(),
                )

        write(
            staging,
            "assets/doom-cores/SOURCES.txt",
            (
                f"Xray: https://github.com/XTLS/Xray-core/tree/{XRAY_VERSION}\n"
                f"Tor: https://github.com/guardianproject/tor-android/tree/{TOR_VERSION}\n"
                f"Aether: https://github.com/CluvexStudio/Aether/tree/{AETHER_VERSION} (AGPL-3.0)\n"
                + (
                    f"Psiphon: https://github.com/Psiphon-Labs/psiphon-tunnel-core/tree/{PSIPHON_VERSION}\n"
                    if include_psiphon
                    else ""
                )
            ).encode(),
        )
        staging.rename(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--without-psiphon", action="store_true")
    parser.add_argument("--out", type=Path, default=OUT)
    parser.add_argument("--download-dir", type=Path)
    parser.add_argument("--psiphon-config", type=Path)
    parser.add_argument("--psiphon-entries", type=Path)
    args = parser.parse_args()
    try:
        stage(
            args.out,
            args.download_dir,
            args.psiphon_config,
            args.psiphon_entries,
            include_psiphon=not args.without_psiphon,
        )
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
