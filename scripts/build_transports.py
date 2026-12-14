"""Cross-build Tor Project Lyrebird as a standalone Android PIE per ABI."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

MODULE = "gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird"
VERSION = "v0.0.0-20261201155143-0332f937b740"
SHA256 = "664a185e2cf66a1d82dc9ab6a77bad02055764ddecd8563b91ffaa19e9ab12e5"
TARGETS = {
    "arm64-v8a": ("arm64", "aarch64-linux-android"),
    "armeabi-v7a": ("arm", "armv7a-linux-androideabi"),
    "x86_64": ("amd64", "x86_64-linux-android"),
}


def build(destination):
    env = dict(os.environ, GOTOOLCHAIN="go1.27.3", GOWORK="off")
    ndk = Path(env["ANDROID_NDK_HOME"])
    tools = ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin"
    with tempfile.TemporaryDirectory() as work:
        result = subprocess.check_output(
            ["go", "mod", "download", "-json", MODULE + "@" + VERSION],
            cwd=work, env=env, text=True)
        module = json.loads(result)
        if hashlib.sha256(Path(module["Zip"]).read_bytes()).hexdigest() != SHA256:
            raise ValueError("Unexpected Lyrebird archive")
        root = Path(module["Dir"])
        docs = destination / "assets/doom-cores/lyrebird"
        docs.mkdir(parents=True, exist_ok=True)
        for name in ("LICENSE", "LICENSE-GPL3.txt"):
            (docs / name).write_bytes((root / name).read_bytes())
        (docs / "SOURCE.txt").write_text(f"https://{MODULE}/-/tree/0332f937b7406783ce894a9e2d300333a82b4790\n")
        for abi, (arch, target) in TARGETS.items():
            output = destination / "jni" / abi / "libdoom_pt.so"
            output.parent.mkdir(parents=True, exist_ok=True)
            if (output.parent / "libpsiphontunnel.so").exists():
                worker = Path(__file__).resolve().parents[1] / "app/native/psiphon_worker.c"
                subprocess.run([str(tools / f"{target}26-clang"), "-fPIE", "-pie", "-O2",
                                "-Wl,-z,max-page-size=16384", str(worker), "-ldl", "-o",
                                str(output.with_name("libdoom_psiphon.so"))], check=True)
            subprocess.run(["go", "build", "-mod=readonly", "-trimpath", "-buildvcs=false",
                            "-buildmode=pie", "-ldflags=-s -w -checklinkname=0 -extldflags=-Wl,-z,max-page-size=16384",
                            "-o", str(output.absolute()), "./cmd/lyrebird"],
                           cwd=root, env=dict(env, GOOS="android", GOARCH=arch, CGO_ENABLED="1",
                                              GOARM="7", CC=str(tools / f"{target}26-clang")), check=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]))
