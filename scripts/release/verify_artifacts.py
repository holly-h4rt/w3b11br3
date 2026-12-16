#!/usr/bin/env python3
"""Verifies signed release artifacts and writes release.json.

plans/APP_UPDATER_IMPLEMENTATION_PLAN.md, 9.1 (`verify` job) and 9.3. Runs on
the artifacts as they will be published, after re-signing:

- every APK: signer equals the production fingerprint; package, version
  code, version name and native ABI from `aapt2 dump badging`; the embedded
  build manifest's identity matches the variant that was built and the tag;
- the package is the track's (`eu.w3b11br3.gecko`, `.alpha`) and the version
  name is the tag's, both as the artifact declares them and in its build
  manifest;
- exactly two GitHub APKs (two renderers times one ABI); all artifacts agree
  on their component identities, and none of them is unknown or missing;
- isolation (9.3): no confirmation-free install permission in any GitHub APK
  (#722: every self-update shows Android's confirmation). The dex check here
  (no Play Core in GitHub APKs) only catches an unminified build: R8 renames
  what it keeps. The `build` job checks each variant's R8 mapping, which lists
  the original name of every class left in it;
- release-note summaries within the limits of 5.2.

Then writes release.json for the updates repository, which reads it as data
only (9.2).

Usage:
  verify_artifacts.py --tag v0.50.0 --apk-dir out/apks
      --build-tools $ANDROID_HOME/build-tools/37.0.0
      --out release.json
"""

import argparse
import hashlib
import json
import re
import subprocess
import sys
import zipfile
from pathlib import Path

PRODUCTION_FINGERPRINT = (
    "8f526e1e53d6bd4dfbf4f4b93c2a91ecb5cb8da5e14ad94c2570e1e3c713527f"
)
REPO_DOWNLOAD = "https://github.com/holly-h4rt/w3b11br3/releases/download"
REPO_TAG = "https://github.com/holly-h4rt/w3b11br3/releases/tag"
ABI_DIGITS = {"arm64-v8a": 3}
# The catalogue the updates repository signs is per package (5.2).
PACKAGE_IDS = {"stable": "eu.w3b11br3.gecko", "alpha": "eu.w3b11br3.gecko.alpha"}
# Published names, unchanged by the distribution dimension (F4).
APK_NAME = re.compile(
    r"^app-(?P<flavor>stable|stableImpeller|alpha|alphaImpeller)-(?P<abi>arm64-v8a)-release\.apk$"
)
MANIFEST_ENTRY = "assets/w3b11br3/build_manifest.json"
SHIPPED_LANGUAGES = {"en", "de", "es", "id", "ru", "zh"}
MAX_SUMMARY_CHARS = 2000
MAX_SUMMARY_BYTES = 3 * 1024
# The app's BuildComponent wire names (pigeons/app_update.dart). Clients read a
# missing entry as unknown, so every one of them must be in the manifest.
REQUIRED_COMPONENTS = ("gecko", "androidComponents", "applicationServices", "tor", "singbox")
# Lets Android skip the install confirmation. Declared by no variant (#722).
CONFIRMATION_FREE_PERMISSION = "android.permission.UPDATE_PACKAGES_WITHOUT_USER_ACTION"

errors: list[str] = []


def fail(message: str) -> None:
    errors.append(message)
    print(f"FAIL: {message}", file=sys.stderr)


def run(*args: str) -> str:
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def dex_bytes(zip_path: Path, prefix: str = "") -> bytes:
    with zipfile.ZipFile(zip_path) as z:
        return b"".join(
            z.read(n) for n in z.namelist() if re.fullmatch(rf"{prefix}classes\d*\.dex", n)
        )


def apk_signers(apksigner: Path, apk: Path) -> list[str]:
    out = run(str(apksigner), "verify", "--print-certs", str(apk))
    return re.findall(r"certificate SHA-256 digest: ([0-9a-f]{64})", out)


def badging(aapt2: Path, apk: Path) -> dict:
    return parse_badging(run(str(aapt2), "dump", "badging", str(apk)))


def parse_badging(out: str) -> dict:
    package = re.search(r"package: name='([^']+)' versionCode='(\d+)'", out)
    name = re.search(r" versionName='([^']*)'", out)
    # Recent aapt2 versions call this minSdkVersion; older tools use sdkVersion.
    sdk = re.search(r"^(?:minSdkVersion|sdkVersion):\s*'(\d+)'", out, re.MULTILINE)
    abis = re.search(r"native-code: (.+)", out)
    permissions = re.findall(r"^uses-permission(?:-sdk-23)?: name='([^']+)'", out, re.MULTILINE)
    if package is None:
        raise ValueError("aapt2 badging has no package name and numeric versionCode")
    if sdk is None:
        raise ValueError("aapt2 badging has no numeric minimum SDK (minSdkVersion or sdkVersion)")
    return {
        "package": package.group(1),
        "versionCode": int(package.group(2)),
        "versionName": name.group(1) if name else None,
        "minSdk": int(sdk.group(1)),
        "abis": sorted(re.findall(r"'([^']+)'", abis.group(1))) if abis else [],
        "permissions": sorted(set(permissions)),
    }


def expected_version_name(tag: str, track: str) -> str:
    # Exactly the tag's version plus the track's suffix: a prefix would let
    # alpha-1 accept alpha-12.
    return tag.removeprefix("v") + ("-alpha" if track == "alpha" else "")


def check_package_and_name(
    name: str, package: str, version_name: str | None, manifest: dict, *, tag: str, track: str
) -> None:
    """The package and version name, as the artifact declares them and as its
    build manifest records them, against what the tag and track mean."""
    expected_package = PACKAGE_IDS[track]
    if package != expected_package:
        fail(f"{name}: package {package}, expected {expected_package}")
    if manifest.get("packageId") != expected_package:
        fail(f"{name}: build manifest packageId {manifest.get('packageId')}, expected {expected_package}")
    expected_name = expected_version_name(tag, track)
    if version_name != expected_name:
        fail(f"{name}: versionName {version_name} is not {expected_name} ({tag})")
    if manifest.get("versionName") != expected_name:
        fail(f"{name}: build manifest versionName {manifest.get('versionName')} is not {expected_name} ({tag})")


def check_identity(name: str, manifest: dict, expected: dict[str, str]) -> None:
    for key, value in expected.items():
        if manifest.get(key) != value:
            fail(f"{name}: build manifest {key}={manifest.get(key)}, expected {value}")


def check_artifact_set(apks: list[Path], track: str) -> None:
    expected = {
        f"app-{track}{suffix}-{abi}-release.apk"
        for suffix in ("", "Impeller")
        for abi in ABI_DIGITS
    }
    actual = {apk.name for apk in apks}
    if missing := expected - actual:
        fail(f"missing APKs: {', '.join(sorted(missing))}")
    if unexpected := actual - expected:
        fail(f"unexpected APKs: {', '.join(sorted(unexpected))}")


def is_identified(entry: object) -> bool:
    """Whether the app reads this entry as something other than unknown
    (componentIdentityFromJson): not bundled, or known with a version."""
    if not isinstance(entry, dict):
        return False
    if entry.get("status") == "notBundled":
        return True
    version = entry.get("version")
    return entry.get("status") == "known" and isinstance(version, str) and version != ""


def check_components(name: str, actual: dict, expected: dict | None) -> dict:
    # release.json has one shared component map, so no target may silently
    # inherit the identities of a different build. An empty map still counts.
    if expected is not None:
        if actual != expected:
            fail(f"{name}: build manifest components differ from the other release artifacts")
        return expected
    # A component the build could not identify, or left out, would reach users
    # as an unexplained "unknown" in the update dialog, so it blocks the
    # release. Checked on the first artifact only: the others must equal it.
    for component in sorted(set(REQUIRED_COMPONENTS) | set(actual)):
        if component not in actual:
            fail(f"{name}: component {component} is missing from the build manifest")
        elif not is_identified(actual[component]):
            fail(f"{name}: component {component} is not identified in the build manifest")
    return actual


def read_manifest(zip_path: Path, entry: str) -> dict:
    with zipfile.ZipFile(zip_path) as z:
        return json.loads(z.read(entry))


def summaries(notes_dir: Path) -> dict[str, str]:
    result = {}
    for file in sorted(notes_dir.glob("summary.*.md")):
        locale = file.name.removeprefix("summary.").removesuffix(".md")
        text = file.read_text(encoding="utf-8").strip()
        if locale not in SHIPPED_LANGUAGES:
            fail(f"{file}: {locale} is not a shipped language")
            continue
        # The app counts UTF-16 code units, as Dart's String.length does.
        chars = len(text.encode("utf-16-le")) // 2
        if chars > MAX_SUMMARY_CHARS or len(text.encode()) > MAX_SUMMARY_BYTES:
            fail(f"{file}: over {MAX_SUMMARY_CHARS} characters or {MAX_SUMMARY_BYTES} bytes")
            continue
        result[locale] = text
    if result and "en" not in result:
        fail(f"{notes_dir}: summaries need an en version")
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tag", required=True)
    # The workflow's build type, so the two never disagree.
    parser.add_argument("--prerelease", required=True, choices=["true", "false"])
    parser.add_argument("--apk-dir", required=True, type=Path)
    parser.add_argument("--build-tools", required=True, type=Path)
    parser.add_argument("--notes-dir", type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    tag = args.tag
    app_version = tag.removeprefix("v")
    prerelease = args.prerelease == "true"
    track = "alpha" if prerelease else "stable"
    apksigner = args.build_tools / "apksigner"
    aapt2 = args.build_tools / "aapt2"

    targets = []
    components = None
    sequence = None

    apks = sorted(args.apk_dir.glob("*.apk"))
    check_artifact_set(apks, track)
    if errors:
        print(f"{len(errors)} check(s) failed", file=sys.stderr)
        return 1
    for apk in apks:
        match = APK_NAME.match(apk.name)
        if not match:
            fail(f"{apk.name}: not a published APK name")
            continue
        flavor, abi = match.group("flavor"), match.group("abi")
        renderer = "impeller" if flavor.endswith("Impeller") else "skia"
        if not flavor.startswith(track):
            fail(f"{apk.name}: {flavor} APK in a {track} release")

        signers = apk_signers(apksigner, apk)
        if signers != [PRODUCTION_FINGERPRINT]:
            fail(f"{apk.name}: signed by {signers}, expected the production certificate")

        try:
            info = badging(aapt2, apk)
        except ValueError as error:
            fail(f"{apk.name}: {error}")
            continue
        manifest = read_manifest(apk, MANIFEST_ENTRY)
        check_identity(apk.name, manifest, {"distribution": "github", "track": track, "renderer": renderer})
        seq = manifest["logicalReleaseSequence"]
        if info["versionCode"] != seq * 10 + ABI_DIGITS[abi]:
            fail(f"{apk.name}: versionCode {info['versionCode']} != {seq}*10+{ABI_DIGITS[abi]}")
        if info["abis"] != [abi]:
            fail(f"{apk.name}: native code {info['abis']}, expected {abi}")
        check_package_and_name(
            apk.name, info["package"], info["versionName"], manifest, tag=tag, track=track
        )
        if b"Lcom/google/android/play/core/appupdate/" in dex_bytes(apk):
            fail(f"{apk.name}: GitHub APK contains Play Core")
        if CONFIRMATION_FREE_PERMISSION in info["permissions"]:
            fail(f"{apk.name}: declares {CONFIRMATION_FREE_PERMISSION}")

        if sequence is not None and seq != sequence:
            fail(f"{apk.name}: release sequence {seq} differs from {sequence}")
        sequence = seq
        components = check_components(apk.name, manifest["components"], components)

        targets.append({
            "id": f"{tag}/github/{track}/{renderer}/{abi}",
            "distribution": "github",
            "track": track,
            "renderer": renderer,
            "abi": abi,
            "versionCode": info["versionCode"],
            "minSdk": info["minSdk"],
            "artifact": {
                "url": f"{REPO_DOWNLOAD}/{tag}/{apk.name}",
                "byteLength": apk.stat().st_size,
                "sha256": sha256(apk),
            },
        })

    notes = {"url": f"{REPO_TAG}/{tag}"}
    if args.notes_dir and args.notes_dir.is_dir():
        summary = summaries(args.notes_dir)
        if summary:
            notes["summary"] = summary

    if errors:
        print(f"{len(errors)} check(s) failed", file=sys.stderr)
        return 1

    release = {
        "schemaVersion": 1,
        "packageId": PACKAGE_IDS[track],
        "releaseId": tag,
        "appVersion": app_version,
        "logicalReleaseSequence": sequence,
        "prerelease": prerelease,
        "targets": targets,
        "components": components,
        "releaseNotes": notes,
    }
    args.out.write_text(json.dumps(release, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"wrote {args.out} with {len(targets)} targets")
    return 0


if __name__ == "__main__":
    sys.exit(main())
