"""Prepare gated, signed Android development/return drafts. Never publish a release."""
import argparse
import hashlib
import json
import os
import re
import subprocess
import zipfile
from pathlib import Path

from github_read import get

REPO = "drachescript/spicychat-qol-android"
API = "https://api.github.com/repos/" + REPO
URL = "https://github.com/" + REPO
PACKAGE = "uk.drache.spicychatqol"
PREFIX = "android-preview-"
MAX_CODE = 2100000000
TAG = re.compile(r"android-preview-v((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)-dev\.([1-9]\d*))-([1-9]\d*)-([1-9]\d*)", re.ASCII)
STABLE = re.compile(r"v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", re.ASCII)
SHA = re.compile(r"[0-9a-f]{40}")
DIGEST = re.compile(r"[0-9a-f]{64}")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def api(path):
    return json.loads(get(API + path))


def reserve(tag):
    match = TAG.fullmatch(tag)
    require(match is not None and len(tag) <= 128, "Invalid preview reservation tag")
    name, sequence, dev, recovery = match.groups()
    dev, recovery = int(dev), int(recovery)
    require(0 < dev <= recovery <= MAX_CODE and recovery in (dev, dev + 1),
            "Reserve one same-code pair or consecutive legacy APK codes")
    return name, int(sequence), dev, recovery


def floor(tags, exclude=None):
    rows = [reserve(tag) for tag in tags if tag != exclude]
    # An equal code may be shared only by the two APKs in one reservation.
    codes = [code for row in rows for code in set(row[2:])]
    require(len(set(codes)) == len(codes), "Overlapping preview reservations")
    return max(codes, default=0)


def remote_refs():
    result = {}
    for line in git("ls-remote", "--refs", "origin", "refs/heads/main",
                    "refs/heads/dev", "refs/tags/android-preview-*").splitlines():
        sha, ref = line.split("\t")
        require(SHA.fullmatch(sha) and ref not in result, "Invalid remote ref")
        result[ref] = sha
    return result


def tags(refs):
    return [ref.removeprefix("refs/tags/") for ref in refs
            if ref.startswith("refs/tags/" + PREFIX)]


def stable_guard(code):
    require(0 < code <= MAX_CODE, "Invalid stable build code")
    reserved = floor(tags(remote_refs()))
    require(code > reserved, f"Stable build code must exceed reserved preview/return code {reserved}")
    published = stable_metadata(api("/releases/latest"))["versionCode"]
    require(code > published, f"Stable build code must exceed published stable code {published}")
    print(f"PASS: stable code {code} exceeds reservation floor {reserved} and published stable code {published}")


def stable_metadata(release):
    tag = release["tag_name"]
    require(STABLE.fullmatch(tag) and not release["draft"] and not release["prerelease"],
            "Latest release is not stable")
    name = "SpicyChat-QOL-Android-" + tag + ".apk"
    assets = {}
    for asset in release["assets"]:
        require(asset["name"] not in assets, "Duplicate stable asset")
        assets[asset["name"]] = asset
    def asset(filename):
        a = assets[filename]
        require(a["browser_download_url"] == f"{URL}/releases/download/{tag}/{filename}"
                and isinstance(a["size"], int) and a["size"] > 0
                and re.fullmatch(r"sha256:[0-9a-f]{64}", a.get("digest") or ""),
                "Invalid stable asset identity")
        return a
    meta = asset("update.json")
    raw = get(meta["browser_download_url"], limit=65536)
    require(len(raw) == meta["size"] and "sha256:" + hashlib.sha256(raw).hexdigest() == meta["digest"],
            "Stable metadata digest mismatch")
    data = json.loads(raw)
    code = data["versionCode"]
    actual_name = data["apkFile"]
    require(isinstance(actual_name, str) and
            (actual_name == name or (type(code) is int and
             re.fullmatch(re.escape(name[:-4]) + rf"-build-{code}-[0-9a-f]{{16}}\.apk", actual_name)
             and actual_name.endswith("-" + data["sha256"][:16] + ".apk"))),
            "Unsupported stable APK asset name")
    name = actual_name
    apk = asset(name)
    require(type(code) is int and 0 < code <= MAX_CODE and data["versionName"] == tag[1:]
            and data["tag"] == tag and data["packageName"] == PACKAGE
            and data["apkFile"] == name and data["apkUrl"] == apk["browser_download_url"]
            and "sha256:" + data["sha256"] == apk["digest"], "Stable metadata mismatch")
    return {"tag": tag, "versionName": tag[1:], "versionCode": code,
            "apkFile": name, "sha256": data["sha256"], "size": apk["size"],
            "releaseId": release["id"], "assetId": apk["id"]}


def validation(branch, sha):
    rows = api(f"/actions/workflows/android-validate.yml/runs?head_sha={sha}&event=push&per_page=20")["workflow_runs"]
    for row in rows:
        if (row["head_sha"] == sha and row["head_branch"] == branch
                and row["event"] == "push" and row["status"] == "completed"
                and row["conclusion"] == "success"):
            return {"id": row["id"], "attempt": row["run_attempt"]}
    raise ValueError(f"No successful exact-SHA validation for {branch}")


def plan():
    require(os.environ["GITHUB_REPOSITORY"] == REPO, "Unexpected repository")
    request = os.environ["GITHUB_REF"].removeprefix("refs/tags/")
    version, sequence, dev_code, return_code = reserve(request)
    refs = remote_refs()
    dev_sha = git("rev-parse", "HEAD")
    require(refs.get("refs/tags/" + request) == dev_sha
            and refs.get("refs/heads/dev") == dev_sha, "Reservation must be a lightweight tag on current dev")
    # Include every reservation, even abandoned ones; never recycle codes.
    floor(tags(refs))
    require(dev_code > floor(tags(refs), exclude=request), "Preview code does not exceed earlier reservations")
    stable = stable_metadata(api("/releases/latest"))
    stable_sha = api("/commits/" + stable["tag"])["sha"]
    require(SHA.fullmatch(stable_sha) and refs.get("refs/heads/main") == stable_sha,
            "Current main must be the exact published stable tag; hotfix/source mismatch requires review")
    require(dev_code > stable["versionCode"], "Preview code must exceed current stable")
    require(tuple(map(int, version.split("-")[0].split("."))) >=
            tuple(map(int, stable["versionName"].split("."))), "Preview version precedes stable")
    # The stable branch must enforce reservations before signed testing.
    stable_workflow = git("show", stable_sha + ":.github/workflows/android-release.yml")
    require("DS_ANDROID_GLOBAL_BUILD_CODE_FLOOR" in stable_workflow
            and "development_release.py guard-stable" in stable_workflow,
            "Stable reservation guard has not been deployed")
    if dev_code == return_code:
        for sha in (stable_sha, dev_sha):
            policy = git("show", sha + ":android_app/lib/services/android_release_channel.dart")
            require("isReciprocalSwitchPair" in policy and "sameCodeSwitchVerified" in policy,
                    "Same-code switching support must be deployed on both APK sources")
    require(git("merge-base", "--is-ancestor", stable_sha, dev_sha) == "",
            "Development must include current stable")
    return {"request": request, "stable": stable, "stableCommit": stable_sha,
            "devCommit": dev_sha, "devVersion": version, "devCode": dev_code,
            "returnCode": return_code, "devTag": "v" + version,
            "returnTag": stable["tag"] + "-return." + str(return_code),
            "devValidation": validation("dev", dev_sha),
            "stableValidation": validation("main", stable_sha)}


def write(path, data):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def emit(plan):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        values = {k: plan[k] for k in ("devCommit", "stableCommit", "devVersion", "devCode",
                                        "returnCode", "devTag", "returnTag")}
        values.update(stableVersion=plan["stable"]["versionName"], stableTag=plan["stable"]["tag"],
                      stableApk=plan["stable"]["apkFile"],
                      devRun=plan["devValidation"]["id"], devAttempt=plan["devValidation"]["attempt"],
                      stableRun=plan["stableValidation"]["id"], stableAttempt=plan["stableValidation"]["attempt"])
        for k, v in values.items():
            out.write(f"{k}={v}\n")


def apk_digest(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def parse_signer(report):
    counts = re.findall(r"(?im)^Number of signers:[ \t]*(\d+)[ \t]*\r?$", report)
    actual = re.findall(
        r"(?im)^(Signer #\d+ |V[123](?:\.[12])? Signer: )certificate(?: #1)? SHA-256 digest:[ \t]*([0-9a-f]{64})[ \t]*\r?$",
        report)
    require(counts == ["1"] and len(actual) == 1,
            "APK must have exactly one verified signer")
    label, digest = actual[0]
    require(label.lower() == "signer #1 " or label.lower().startswith("v"),
            "Unexpected APK signer identity")
    return digest.lower()


def signer(apk, tools):
    report = subprocess.check_output([str(tools / "apksigner"), "verify", "--verbose",
                                      "--print-certs", str(apk)], text=True)
    return parse_signer(report)


def verify_apk(apk, tools, name, code, expected_signer, source=None):
    require(signer(apk, tools) == expected_signer, "APK signing identity differs from published stable")
    report = subprocess.check_output([str(tools / "aapt"), "dump", "badging", str(apk)], text=True)
    line = next((l for l in report.splitlines() if l.startswith("package: ")), "")
    require(f"name='{PACKAGE}'" in line and f"versionCode='{code}'" in line
            and f"versionName='{name}'" in line and "sdkVersion:'24'" in report.splitlines(),
            "APK package/version/SDK mismatch")
    if source is not None:
        with zipfile.ZipFile(apk) as archive:
            require(archive.testzip() is None, "APK ZIP integrity failure")
            for directory in ("js", "css", "options", "native"):
                for item in (source / "assets" / directory).iterdir():
                    if item.is_file() and not item.name.startswith("."):
                        asset = "assets/flutter_assets/" + item.relative_to(source).as_posix()
                        require(hashlib.sha256(archive.read(asset)).hexdigest() == apk_digest(item),
                                "Stale bundled asset: " + asset)
            for abi in ("armeabi-v7a", "arm64-v8a", "x86_64"):
                require(f"lib/{abi}/libapp.so" in archive.namelist(), "Missing ABI: " + abi)


def verify_pair(p, out, reference, tools):
    stable = p["stable"]
    require(reference.stat().st_size == stable["size"] and apk_digest(reference) == stable["sha256"],
            "Published stable APK digest mismatch")
    cert = signer(reference, tools)
    verify_apk(reference, tools, stable["versionName"], stable["versionCode"], cert)
    for channel, tag, version, code, commit, source in (
        ("development", p["devTag"], p["devVersion"], p["devCode"], p["devCommit"], Path("android_app")),
        ("stable", p["returnTag"], stable["versionName"], p["returnCode"], p["stableCommit"], Path("stable-source/android_app")),
    ):
        folder = out / channel
        apk = folder / f"SpicyChat-QOL-Android-{tag}.apk"
        verify_apk(apk, tools, version, code, cert, source)
        digest = apk_digest(apk)
        data = {"schemaVersion": 1, "available": False, "channel": channel,
                "packageId": PACKAGE, "versionName": version, "versionCode": code,
                "tag": tag, "apkUrl": f"{URL}/releases/download/{tag}/{apk.name}",
                "sha256": digest, "deviceCompatibilityVerified": False}
        if p["devCode"] == p["returnCode"]:
            data.update(schemaVersion=2, sameCodeSwitchVerified=False,
                        switchPeerVersionName=stable["versionName"] if channel == "development" else p["devVersion"])
        if channel == "stable":
            data.update(returnCompatible=False, verifiedReturnFromCodes=[])
        write(folder / "manifest.candidate.json", data)
        write(folder / "build-evidence.json", {"plan": p, "sourceCommit": commit,
                                               "signerSha256": cert, "apkSha256": digest})
        (folder / "SHA256SUMS.txt").write_text(f"{digest}  {apk.name}\n", encoding="ascii")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["plan", "recheck", "guard-stable", "verify-pair"])
    parser.add_argument("--code", type=int)
    parser.add_argument("--file", type=Path, default=Path("preview-plan.json"))
    parser.add_argument("--out", type=Path, default=Path("preview-output"))
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--tools", type=Path)
    args = parser.parse_args()
    if args.mode == "guard-stable":
        stable_guard(args.code)
    elif args.mode == "plan":
        p = plan()
        write(args.file, p)
        emit(p)
    elif args.mode == "recheck":
        require(plan() == json.loads(args.file.read_text()), "Preview inputs changed; replan")
    else:
        verify_pair(json.loads(args.file.read_text()), args.out, args.reference, args.tools)


if __name__ == "__main__":
    main()
