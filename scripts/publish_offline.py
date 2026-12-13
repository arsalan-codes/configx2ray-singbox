"""Publish a reviewed main build without sharing the Android signing key."""
import json
from pathlib import Path
import re
import subprocess
import sys

from apk_signing import sign
from prepare_app_release import ANDROID_ABIS, REPO, version


def api(endpoint):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/{endpoint}"]))


def main(run_id, folder):
    if not run_id.isdigit():
        raise ValueError("Invalid run ID")
    run = api("actions/runs/" + run_id)
    sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    if (run["path"] != ".github/workflows/build-app-release.yml" or
            run["event"] != "workflow_dispatch" or run["head_branch"] != "main" or
            run["head_sha"] != sha or run["conclusion"] != "success" or
            api("commits/main")["sha"] != sha):
        raise ValueError("Require successful build of reviewed HEAD on main")
    jobs = api(f"actions/runs/{run_id}/jobs")["jobs"]
    job, = [j for j in jobs if j["name"] == "android" and j["conclusion"] == "success"]
    notices = api(f"check-runs/{job['id']}/annotations?per_page=100")
    request, = [json.loads(n["message"]) for n in notices if n["title"] == "APK digests"]
    app_version, _ = version()
    expected = {f"DoomVpn-{app_version}-{abi}.apk" for abi, _ in ANDROID_ABIS.values()}
    if set(request) != expected or not all(re.fullmatch("[a-f0-9]{64}", d) for d in request.values()):
        raise ValueError("Unexpected signing request")
    data = {"run_id": run_id, "signatures": json.dumps(sign(request, Path(folder)))}
    subprocess.run(["gh", "workflow", "run", "publish-app.yml", "-R", REPO,
                    "--ref", "main", "--json"], input=json.dumps(data), text=True, check=True)


if __name__ == "__main__":
    main(*sys.argv[1:])
