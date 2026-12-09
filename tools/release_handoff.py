"""Bind Android validation and publication to the existing stable QoL event contract."""
import argparse
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
from review_stable_qol import release_event
from verify_qol_release import get, digest, check_zip
from verify_release_event import validate

API = "https://api.github.com/repos/drachescript/spicychat-qol-extension"
REPO = "drachescript/spicychat-qol-extension"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def source_fingerprint(root, event):
    root = Path(root)
    require(git(root, "rev-parse", "HEAD") == event["commit"], "QoL checkout mismatch")
    require(not git(root, "status", "--porcelain", "--untracked-files=no"), "Modified QoL source")
    raw = (root / "manifest.json").read_bytes()
    require(json.loads(raw)["version"] == event["tag"][1:], "Manifest version mismatch")
    return {"tree": git(root, "rev-parse", "HEAD^{tree}"), "manifestSha256": digest(raw)}


def verify_packages(event, root):
    # Reuse existing reviewed archive and selected-source checks. No extraction.
    url = f"https://github.com/{REPO}/releases/download/{event['tag']}/"
    def download(name):
        data = get(url + name)
        require("sha256:" + digest(data) == event["assets"][name], "Published asset changed: " + name)
        return data
    sums = {}
    for line in download("SHA256SUMS.txt").decode().splitlines():
        m = re.fullmatch(r"([a-f0-9]{64})\s+\*?([A-Za-z0-9._-]+)", line)
        require(m and m[2] not in sums, "Malformed checksum manifest")
        sums[m[2]] = m[1]
    for browser in ("chrome", "firefox"):
        name = f"spicychat-qol-{event['tag']}-{browser}.zip"
        data = download(name)
        require(sums.get(name) == digest(data), "Checksum mismatch: " + name)
        require(all(r["identical"] for r in check_zip(data, event["tag"][1:], Path(root))),
                "Selected packaged source mismatch: " + name)


def require_current(event):
    require(release_event() == event, "Published stable QoL identity changed; revalidate Android")


def verify_evidence(evidence, source, run_id, attempt):
    require(evidence["schema"] == "android-validation-handoff/v1", "Unexpected evidence schema")
    require(evidence["androidCommit"] == source and evidence["validationRun"] == int(run_id)
            and evidence["validationAttempt"] == int(attempt), "Validation source/run mismatch")
    require(evidence["androidCommit"] == git(".", "rev-parse", "HEAD"), "Android checkout mismatch")


def write(path, obj):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(obj, indent=2, sort_keys=True) + "\n")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=["resolve", "seal", "consume", "recheck"])
    p.add_argument("--file", default="handoff/evidence.json")
    p.add_argument("--qol", default="spicychat-qol-extension")
    p.add_argument("--run")
    p.add_argument("--attempt")
    a = p.parse_args()
    if a.mode == "resolve":
        event = release_event()
        write(a.file, {"schema": "android-validation-handoff/v1", "androidCommit": git(".", "rev-parse", "HEAD"),
                       "validationRun": int(os.environ["GITHUB_RUN_ID"]),
                       "validationAttempt": int(os.environ["GITHUB_RUN_ATTEMPT"]), "event": event})
    else:
        e = json.loads(Path(a.file).read_text())
        event = e["event"]
        if a.mode == "seal":
            verify_evidence(e, os.environ["GITHUB_SHA"], os.environ["GITHUB_RUN_ID"], os.environ["GITHUB_RUN_ATTEMPT"])
            e["sourceFingerprint"] = source_fingerprint(a.qol, event)
            verify_packages(event, a.qol)
            require_current(event)
            write(a.file, e)
        else:
            verify_evidence(e, os.environ["RELEASE_SHA"], a.run, a.attempt)
            require("sourceFingerprint" in e, "Unsealed validation evidence")
            require_current(event)
            if a.mode == "recheck":
                require(source_fingerprint(a.qol, event) == e["sourceFingerprint"], "QoL source fingerprints changed")
    if a.mode in ("resolve", "consume"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            out.write(f"tag={event['tag']}\nsha={event['commit']}\n")


if __name__ == "__main__":
    main()
