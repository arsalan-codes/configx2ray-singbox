#!/usr/bin/env python3
"""Package the Flutter client and prepare a verified update feed."""

import argparse
import tor_windows
import base64
import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path
import re
import shutil
import sys
import subprocess
from tempfile import TemporaryDirectory
from prepare_android_cores import (
    PSIPHON_SHA256,
    PSIPHON_VERSION,
    download,
    verify as verify_download,
)
from zipfile import BadZipFile, ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
REPO = "arsalan-codes/configx2ray-singbox"
PACKAGE = "dev.arsalan.arsalan_confs"
XRAY_REPO = "XTLS/Xray-core"
XRAY_VERSION = "v26.11.9"
XRAY_ARCHIVE = "Xray-windows-64.zip"
XRAY_SHA256 = "1262522266337b824f07beb8e1375786b437683b3890105469088f8e17e0a69d"
XRAY_EXE_SHA256 = "1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185"
XRAY_FILES = ("xray.exe", "geoip.dat", "geosite.dat", "LICENSE")
AETHER_REPO = "CluvexStudio/Aether"
AETHER_VERSION = "v2.5.0"
AETHER_ARCHIVE = "aether-windows-x86_64.zip"
AETHER_SHA256 = "5e1200abf0c4ad0ed26677d4af8622b08aa4adb8005abd9bd28ed1e03102ed0e"
AETHER_EXE_SHA256 = "c6d9c4d02a753360213726d200104216079729b46751f512c52559c131cd8cd0"
ANDROID_ABIS = {
    "android_arm64": ("arm64-v8a", 2),
    "android_armv7": ("armeabi-v7a", 1),
    "android_x64": ("x86_64", 4),
}


def sha256(stream):
    digest = hashlib.sha256()
    for block in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(block)
    return digest.hexdigest()


def output(*args):
    return subprocess.check_output(args, text=True)


def version():
    return re.search(
        r"^version: (\d+\.\d+\.\d+)\+(\d+)$",
        (ROOT / "app/pubspec.yaml").read_text(encoding="utf-8"),
        re.M,
    ).groups()


def package_windows(
    build,
    destination,
    archive,
    *,
    include_psiphon=True,
    psiphon_archive=None,
):
    app_version, _ = version()
    for name in ("DoomVpn.exe", "flutter_windows.dll", "data/app.so"):
        if not (build / name).is_file():
            raise ValueError(f"Windows build is missing {name}")
    if (build / "xray").exists() or (build / "xray.exe").exists():
        raise ValueError(
            "Use a clean Windows build directory before adding bundled Xray."
        )
    if destination.is_relative_to(build):
        raise ValueError(
            "The release output directory must be outside the Windows build directory."
        )
    destination.mkdir(parents=True, exist_ok=True)
    target = destination / f"DoomVpn-{app_version}-windows-x64.zip"
    if target.exists():
        raise ValueError(f"Output already exists: {target}")
    with TemporaryDirectory(dir=destination) as temporary:
        temp = Path(temporary)
        if archive is None:
            subprocess.run(
                [
                    "gh",
                    "release",
                    "download",
                    XRAY_VERSION,
                    "--repo",
                    XRAY_REPO,
                    "--pattern",
                    XRAY_ARCHIVE,
                    "--dir",
                    str(temp),
                ],
                check=True,
            )
            archive = temp / XRAY_ARCHIVE
        with archive.open("rb") as stream:
            if sha256(stream) != XRAY_SHA256:
                raise ValueError(
                    "Xray archive SHA-256 does not match the pinned upstream release."
                )
        tor = temp / tor_windows.NAME
        tor_windows.fetch(tor)
        staged = temp / "release.zip"
        with ZipFile(archive) as upstream, ZipFile(staged, "w", ZIP_DEFLATED) as bundle:
            for file in sorted(build.rglob("*")):
                if file.is_symlink():
                    raise ValueError(f"Unexpected symlink in Windows build: {file}")
                if file.is_file():
                    bundle.write(file, file.relative_to(build).as_posix())
            for name, content in tor_windows.files(tor):
                bundle.writestr(f"tor-bundle/{name}", content)
            bundle.writestr(
                "tor-bundle/SOURCE.txt",
                f"Tor Project expert bundle {tor_windows.VERSION}\n"
                "https://www.torproject.org/download/tor/\n",
            )
            if include_psiphon:
                # A pre-downloaded archive keeps an offline or flaky build
                # reproducible; its hash is checked like the downloaded copy.
                package = (
                    verify_download(psiphon_archive, PSIPHON_SHA256)
                    if psiphon_archive is not None
                    else download(
                        temp,
                        "Psiphon-Client-Library.zip",
                        "Psiphon-Labs/psiphon-tunnel-core",
                        PSIPHON_VERSION,
                        PSIPHON_SHA256,
                    )
                )
                with ZipFile(package) as client:
                    bundle.writestr(
                        "psiphon/psiphontunnel.dll",
                        client.read(
                            "Psiphon-Client-Library/windows/amd64/psiphontunnel.dll"
                        ),
                    )
                    bundle.writestr(
                        "psiphon/SOURCE.txt",
                        f"GPL-3.0-or-later https://github.com/Psiphon-Labs/psiphon-tunnel-core/tree/{PSIPHON_VERSION}\n",
                    )
            for name in XRAY_FILES:
                bundle.writestr(f"xray/{name}", upstream.read(name))
            bundle.writestr(
                "xray/SOURCE.txt",
                f"Xray-core {XRAY_VERSION}\n"
                f"Corresponding source: https://github.com/{XRAY_REPO}/tree/{XRAY_VERSION}\n"
                f"Upstream release: https://github.com/{XRAY_REPO}/releases/tag/{XRAY_VERSION}\n",
            )
            aether = download(
                temp, AETHER_ARCHIVE, AETHER_REPO, AETHER_VERSION, AETHER_SHA256
            )
            with ZipFile(aether) as upstream:
                executable = upstream.read("aether.exe")
                if hashlib.sha256(executable).hexdigest() != AETHER_EXE_SHA256:
                    raise ValueError(
                        "Aether archive contains an unexpected aether.exe."
                    )
                bundle.writestr("aether/aether.exe", executable)
                for source, document in {
                    "LICENSES/aether-LICENSE.txt": "LICENSE.txt",
                    "LICENSES/THIRD-PARTY-NOTICES.txt": "THIRD-PARTY-NOTICES.txt",
                }.items():
                    bundle.writestr(f"aether/{document}", upstream.read(source))
            bundle.writestr(
                "aether/SOURCE.txt",
                f"Aether {AETHER_VERSION} (AGPL-3.0-or-later)\n"
                f"Corresponding source: https://github.com/{AETHER_REPO}/tree/{AETHER_VERSION}\n"
                f"Upstream release: https://github.com/{AETHER_REPO}/releases/tag/{AETHER_VERSION}\n",
            )
        with ZipFile(staged) as package:
            for name in (
                "tor/tor.exe",
                "tor/pluggable_transports/lyrebird.exe",
                "data/geoip",
                "data/geoip6",
            ):
                if not package.getinfo("tor-bundle/" + name).file_size:
                    raise ValueError(f"Missing Tor file: {name}")
            if sys.platform == "win32":
                for name in package.namelist():
                    if name.startswith("tor-bundle/tor/"):
                        package.extract(name, temp)
                subprocess.run(
                    [str(temp / "tor-bundle/tor/tor.exe"), "--version"],
                    check=True,
                    timeout=20,
                )
        shutil.move(staged, target)
    print(target)


def verify_apk(path, signer, app_version, allowed_codes, apksigner, aapt):
    # Compare the certificate bytes independently of apksigner's human-readable
    # signer labels, which can include SDK ranges instead of signer numbers.
    report = output(apksigner, "verify", "--print-certs-pem", str(path))
    certificates = re.findall(
        r"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----",
        report,
        re.S,
    )
    fingerprints = {
        hashlib.sha256(
            base64.b64decode("".join(pem.split()), validate=True)
        ).hexdigest()
        for pem in certificates
    }
    if fingerprints != {signer}:
        raise ValueError(
            f"{path.name} signing certificate SHA-256: expected {signer}, "
            f"found {sorted(fingerprints) or 'no certificate'}."
        )
    info = output(aapt, "dump", "badging", str(path))
    package = next(
        (line for line in info.splitlines() if line.startswith("package:")), ""
    )
    fields = dict(re.findall(r"(\w+)='([^']*)'", package))
    if (
        fields.get("name") != PACKAGE
        or fields.get("versionName") != app_version
        or fields.get("versionCode") not in allowed_codes
    ):
        observed = {
            key: fields.get(key) for key in ("name", "versionName", "versionCode")
        }
        raise ValueError(f"{path.name} has unexpected package metadata: {observed}")


def verify_android_cores(path, abi, *, include_psiphon=True):
    with ZipFile(path) as apk:
        names = set(apk.namelist())
        found_abis = {
            name.split("/")[1]
            for name in names
            if name.startswith("lib/") and name.endswith(".so")
        }
        if found_abis != {abi}:
            raise ValueError(
                f"{path.name} native ABIs are {sorted(found_abis)} rather than {abi}."
            )
        required = [
            f"lib/{abi}/libtor.so",
            f"lib/{abi}/libdoom_pt.so",
            f"lib/{abi}/libdoom_aether.so",
            "assets/doom-cores/aether/LICENSE.txt",
            "assets/doom-cores/SOURCES.txt",
        ]
        if abi in ("arm64-v8a", "x86_64"):
            required.extend(
                [
                    f"lib/{abi}/libdoom_xray.so",
                    "assets/doom-cores/xray/geoip.dat",
                    "assets/doom-cores/xray/geosite.dat",
                ]
            )
        if include_psiphon and abi in ("arm64-v8a", "armeabi-v7a"):
            required.append(f"lib/{abi}/libpsiphontunnel.so")
        if not include_psiphon and (
            f"lib/{abi}/libpsiphontunnel.so" in apk.namelist()
            or "assets/doom-cores/psiphon/config.json" in apk.namelist()
        ):
            raise ValueError(f"{path.name} unexpectedly bundles Psiphon")
        for name in required:
            if name not in names or apk.getinfo(name).file_size == 0:
                raise ValueError(f"{path.name} is missing a non-empty {name}")


def verify_android(
    assets, signer, apksigner, aapt, *, include_psiphon=True, fresh=False
):
    app_version, build_code = version()
    files = {}
    for key, (abi, split_id) in ANDROID_ABIS.items():
        path = assets / f"DoomVpn-{app_version}-{abi}.apk"
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f"Missing release artifact: {path}")
        split_version_code = split_id * 1000 + int(build_code)
        allowed_codes = {str(split_version_code)}
        if fresh:
            allowed_codes.add(build_code)
        verify_apk(path, signer, app_version, allowed_codes, apksigner, aapt)
        verify_android_cores(path, abi, include_psiphon=include_psiphon)
        files[key] = path
    return files


def prepare_feed(assets, signer, apksigner, aapt):
    app_version, _ = version()
    tag = f"app-v{app_version}"
    release_url = f"https://github.com/{REPO}/releases"
    previous = json.loads((ROOT / "dist/app-update.json").read_text(encoding="utf-8"))
    if tuple(map(int, app_version.split("."))) <= tuple(
        map(int, previous["latest"].split("."))
    ):
        raise ValueError("The new version must be newer than the live update feed.")
    files = verify_android(assets, signer, apksigner, aapt)
    files["windows"] = assets / f"DoomVpn-{app_version}-windows-x64.zip"
    for path in files.values():
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f"Missing release artifact: {path}")
    with ZipFile(files["windows"]) as bundle:
        for name in (
            "DoomVpn.exe",
            "flutter_windows.dll",
            "data/app.so",
            "aether/aether.exe",
            "aether/LICENSE.txt",
            *(f"xray/{name}" for name in XRAY_FILES),
        ):
            if bundle.getinfo(name).file_size == 0:
                raise ValueError(f"Windows bundle contains an empty {name}")
        with bundle.open("xray/xray.exe") as stream:
            if sha256(stream) != XRAY_EXE_SHA256:
                raise ValueError(
                    "Windows bundle contains an unexpected Xray executable."
                )
        with bundle.open("aether/aether.exe") as stream:
            if sha256(stream) != AETHER_EXE_SHA256:
                raise ValueError(
                    "Windows bundle contains an unexpected Aether executable."
                )
    platforms = {}
    for key, path in files.items():
        with path.open("rb") as stream:
            platforms[key] = {
                "url": f"{release_url}/download/{tag}/{path.name}",
                "sha256": sha256(stream),
                "size": path.stat().st_size,
            }
    candidate = assets / "app-update.json"
    manifest = {
        "schema_version": 1,
        "latest": app_version,
        "minimum_supported": previous["minimum_supported"],
        "published_at": datetime.now(timezone.utc)
        .isoformat(timespec="seconds")
        .replace("+00:00", "Z"),
        "release_url": f"{release_url}/tag/{tag}",
        "notes_fa": "اتصال دیگر با انتخاب یک نود مرده قطع نمی‌شود و هستهٔ خودکار خودش نود سالم را برمی‌دارد؛ Aether و زنجیره‌ها دیگر IPv6/UDP را بدون پاسخ نمی‌گذارند، بنابراین تلگرام هم مثل اینستاگرام کار می‌کند. روی اندروید یک نصب تازه لازم است.",
        "notes_en": "Connecting no longer disconnects because the profile pinned a dead node; the automatic core picks a reachable one. Aether and chains reject IPv6/UDP instead of black-holing them, so Telegram works like Instagram. Android needs one fresh install because each build uses a one-time key.",
        "platforms": platforms,
    }
    candidate.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(candidate)


def verify_published(candidate):
    feed = json.loads(candidate.read_text(encoding="utf-8"))
    app_version, _ = version()
    if feed["latest"] != app_version:
        raise ValueError("The candidate feed does not match app/pubspec.yaml.")
    tag = f"app-v{app_version}"
    release = json.loads(output("gh", "api", f"repos/{REPO}/releases/tags/{tag}"))
    if release["draft"] or release["prerelease"]:
        raise ValueError(f"{tag} must be a published stable release.")
    uploaded = {asset["browser_download_url"]: asset for asset in release["assets"]}
    for key in (*ANDROID_ABIS, "windows"):
        expected = feed["platforms"][key]
        actual = uploaded.get(expected["url"])
        if (
            actual is None
            or actual["state"] != "uploaded"
            or actual["size"] != expected["size"]
            or actual["digest"] != f"sha256:{expected['sha256']}"
        ):
            raise ValueError(
                f"The published {key} asset does not match the candidate feed."
            )
    print(f"Verified published assets for {tag}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    windows = commands.add_parser("package-windows")
    windows.add_argument("--without-psiphon", action="store_true")
    windows.add_argument("--build", type=Path, required=True)
    windows.add_argument("--assets", type=Path, required=True)
    windows.add_argument("--xray-archive", type=Path)
    windows.add_argument("--psiphon-archive", type=Path)
    for name in ("prepare-feed", "verify-android"):
        command = commands.add_parser(name)
        command.add_argument("--assets", type=Path, required=True)
        command.add_argument("--android-cert-sha256", required=True)
        command.add_argument("--apksigner", default="apksigner")
        command.add_argument("--aapt", default="aapt")
        if name == "verify-android":
            command.add_argument("--without-psiphon", action="store_true")
            command.add_argument("--fresh-install", action="store_true")
    published = commands.add_parser("verify-published")
    published.add_argument("--feed", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "package-windows":
            package_windows(
                args.build.resolve(),
                args.assets.resolve(),
                args.xray_archive,
                include_psiphon=not args.without_psiphon,
                psiphon_archive=args.psiphon_archive,
            )
        elif args.command == "verify-published":
            verify_published(args.feed)
        else:
            signer = args.android_cert_sha256.replace(":", "").lower()
            if not re.fullmatch(r"[a-f0-9]{64}", signer):
                raise ValueError(
                    "Supply the SHA-256 certificate fingerprint from an installed release."
                )
            if args.command == "verify-android":
                paths = verify_android(
                    args.assets,
                    signer,
                    args.apksigner,
                    args.aapt,
                    include_psiphon=not args.without_psiphon,
                    fresh=args.fresh_install,
                )
                print(
                    "Verified Android packages:",
                    ", ".join(path.name for path in paths.values()),
                )
            else:
                prepare_feed(args.assets, signer, args.apksigner, args.aapt)
    except (
        BadZipFile,
        ValueError,
        KeyError,
        OSError,
        subprocess.SubprocessError,
    ) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
