#!/usr/bin/env python3
"""Wait for an uploaded iOS build in App Store Connect and distribute to TestFlight."""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    assert der[0] == 0x30
    i = 1
    ln = der[i]
    i += 1
    if ln & 0x80:
        n = ln & 0x7F
        ln = int.from_bytes(der[i : i + n], "big")
        i += n
    parts = []
    for _ in range(2):
        assert der[i] == 0x02
        i += 1
        ln = der[i]
        i += 1
        if ln & 0x80:
            n = ln & 0x7F
            ln = int.from_bytes(der[i : i + n], "big")
            i += n
        parts.append(der[i : i + ln].lstrip(b"\x00").rjust(32, b"\x00"))
        i += ln
    return b"".join(parts)


def make_jwt(key_id: str, issuer_id: str, key_path: str) -> str:
    now = int(time.time())
    header = b64url(
        json.dumps(
            {"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")
        ).encode()
    )
    payload = b64url(
        json.dumps(
            {"iss": issuer_id, "iat": now, "exp": now + 1200}, separators=(",", ":")
        ).encode()
    )
    unsigned = f"{header}.{payload}".encode()
    der = subprocess.check_output(
        ["openssl", "dgst", "-sha256", "-sign", key_path], input=unsigned
    )
    return unsigned.decode() + "." + b64url(der_to_raw(der))


def call(token: str, method: str, path: str, body=None):
    req = urllib.request.Request(API + path, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Accept", "application/json")
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        req.add_header("Content-Type", "application/vnd.api+json")
    try:
        with urllib.request.urlopen(req, data=data, timeout=60) as resp:
            text = resp.read().decode()
            return resp.status, (json.loads(text) if text else {})
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode() or "{}")


def main() -> None:
    token = make_jwt(
        os.environ["ASC_API_KEY_ID"],
        os.environ["ASC_API_ISSUER_ID"],
        os.environ["KEY_PATH"],
    )
    bundle_id = os.environ["APP_BUNDLE_ID"]
    marketing = os.environ["MARKETING_VERSION"]
    build_no = os.environ["BUILD_VERSION"]

    status, apps = call(
        token, "GET", "/apps?" + urllib.parse.urlencode({"filter[bundleId]": bundle_id})
    )
    if status != 200 or not apps.get("data"):
        print(
            f"ERROR: No ASC app found for {bundle_id} (HTTP {status}): {json.dumps(apps)[:400]}",
            file=sys.stderr,
        )
        sys.exit(1)
    app_id = apps["data"][0]["id"]
    print(f"App {bundle_id}: {app_id}")

    build_id = None
    for attempt in range(20):
        status, builds = call(
            token,
            "GET",
            "/builds?"
            + urllib.parse.urlencode(
                {
                    "filter[app]": app_id,
                    "filter[version]": build_no,
                    "include": "preReleaseVersion",
                    "limit": "20",
                }
            ),
        )
        if status == 200:
            prereleases = {
                p["id"]: p["attributes"].get("version")
                for p in builds.get("included", [])
                if p.get("type") == "preReleaseVersions"
            }
            for b in builds.get("data", []):
                rel = b.get("relationships", {}).get("preReleaseVersion", {}).get("data", {})
                if (
                    prereleases.get(rel.get("id")) in (None, marketing)
                    and b["attributes"].get("version") == build_no
                ):
                    build_id = b["id"]
                    break
        if build_id:
            break
        print(f"Waiting for ASC build {marketing} ({build_no}) (attempt {attempt + 1}/20)...")
        time.sleep(30)

    if not build_id:
        print(
            f"ERROR: Build {marketing} ({build_no}) did not finish processing in time.",
            file=sys.stderr,
        )
        sys.exit(1)
    print(f"Build id: {build_id}")

    changelog = os.environ.get("CHANGELOG", "").strip()
    if changelog:
        status, locs = call(
            token, "GET", f"/builds/{build_id}/betaBuildLocalizations?limit=20"
        )
        if status == 200 and locs.get("data"):
            loc_id = locs["data"][0]["id"]
            call(
                token,
                "PATCH",
                f"/betaBuildLocalizations/{loc_id}",
                {
                    "data": {
                        "type": "betaBuildLocalizations",
                        "id": loc_id,
                        "attributes": {"whatsNew": changelog},
                    }
                },
            )
        else:
            call(
                token,
                "POST",
                "/betaBuildLocalizations",
                {
                    "data": {
                        "type": "betaBuildLocalizations",
                        "attributes": {"locale": "en-US", "whatsNew": changelog},
                        "relationships": {
                            "build": {"data": {"type": "builds", "id": build_id}}
                        },
                    }
                },
            )

    status, groups = call(token, "GET", f"/apps/{app_id}/betaGroups?limit=50")
    all_groups = groups.get("data", []) if status == 200 else []
    want_internal = os.environ.get("INTERNAL_GROUP", "").strip()
    want_external = os.environ.get("EXTERNAL_GROUP", "").strip()

    def attach(group: dict) -> None:
        st, resp = call(
            token,
            "POST",
            f"/betaGroups/{group['id']}/relationships/builds",
            {"data": [{"type": "builds", "id": build_id}]},
        )
        name = group["attributes"].get("name")
        if st not in (200, 201, 204):
            print(
                f"WARNING: Attaching to group '{name}' returned HTTP {st}: {json.dumps(resp)[:400]}",
                file=sys.stderr,
            )
        else:
            print(f"Attached to group '{name}' (HTTP {st})")

    internal_matches = [
        g
        for g in all_groups
        if g["attributes"].get("isInternalGroup")
        and (not want_internal or g["attributes"].get("name") == want_internal)
    ]
    if internal_matches:
        attach(internal_matches[0])

    if want_external:
        ext_matches = [
            g
            for g in all_groups
            if not g["attributes"].get("isInternalGroup")
            and g["attributes"].get("name") == want_external
        ]
        if not ext_matches:
            print(
                f"ERROR: External TestFlight group '{want_external}' not found.",
                file=sys.stderr,
            )
            sys.exit(1)
        attach(ext_matches[0])
        st, resp = call(
            token,
            "POST",
            "/betaAppReviewSubmissions",
            {
                "data": {
                    "type": "betaAppReviewSubmissions",
                    "relationships": {
                        "build": {"data": {"type": "builds", "id": build_id}}
                    },
                }
            },
        )
        if st not in (200, 201, 204):
            print(
                f"ERROR: Beta review submission failed (HTTP {st}): {json.dumps(resp)[:400]}",
                file=sys.stderr,
            )
            sys.exit(1)
        print("Submitted build for external TestFlight Beta App Review.")


if __name__ == "__main__":
    main()
