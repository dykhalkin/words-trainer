#!/usr/bin/env python3
"""App Store Connect calls for scripts/testflight.sh.

  asc.py builds                    uploaded builds with their "What to Test"
  asc.py next-build 0.2.0          next build number; fails if that version is already uploaded
  asc.py profile                   install the App Store provisioning profile
  asc.py notes 0.2.0               the CHANGELOG.md entry of that version
  asc.py set-notes 0.2.0 5 MINUTES write that entry into "What to Test" of build 5, waiting for it

Reads ASC_KEY_ID, ASC_ISSUER_ID and (optionally) ASC_KEY_PATH from the environment.
"""
import base64, json, os, subprocess, sys, time, urllib.error, urllib.request

BUNDLE = "com.dykhalkin.ailang"
CHANGELOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "CHANGELOG.md")
# TestFlight's limit for "What to Test".
NOTES_LIMIT = 4000
PROFILE = "AiLang App Store"
PROFILE_DIR = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")
API = "https://api.appstoreconnect.apple.com"


def fail(text):
    print(text, file=sys.stderr)
    sys.exit(1)


KEY_ID = os.environ.get("ASC_KEY_ID") or fail("ASC_KEY_ID is not set")
ISSUER = os.environ.get("ASC_ISSUER_ID") or fail("ASC_ISSUER_ID is not set")
KEY = os.environ.get("ASC_KEY_PATH") or os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8")
os.path.isfile(KEY) or fail(f"Key file not found: {KEY}")


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def token():
    head = {"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}
    body = {"iss": ISSUER, "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"}
    message = b64(json.dumps(head).encode()) + b"." + b64(json.dumps(body).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY],
                         input=message, capture_output=True, check=True).stdout
    # openssl returns the signature as DER; a JWT wants r and s as 32 bytes each
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    r = der[i + 2:i + 2 + der[i + 1]]
    i += 2 + der[i + 1]
    s = der[i + 2:i + 2 + der[i + 1]]
    raw = r.lstrip(b"\0").rjust(32, b"\0") + s.lstrip(b"\0").rjust(32, b"\0")
    return (message + b"." + b64(raw)).decode()


def call(path, payload=None, method=None):
    request = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + token()}, method=method)
    if payload is not None:
        request.data = json.dumps(payload).encode()
        request.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        try:
            return error.code, json.loads(error.read() or b"{}")
        except ValueError:
            return error.code, {}


def errors(body):
    return "; ".join(f"{e.get('title')} {e.get('detail') or ''}".strip() for e in body.get("errors", [])) or "no explanation"


def app_id():
    code, apps = call(f"/v1/apps?filter[bundleId]={BUNDLE}")
    if code != 200:
        fail(f"App record: could not check ({code}: {errors(apps)})")
    return apps["data"][0] if apps.get("data") else None


def list_builds():
    app = app_id() or fail("No app record")
    code, body = call(f"/v1/builds?filter[app]={app['id']}&sort=-uploadedDate&limit=200"
                      "&include=preReleaseVersion,betaBuildLocalizations")
    if code != 200:
        fail(f"Could not list builds ({code}: {errors(body)})")
    included = {i["id"]: i["attributes"] for i in body.get("included", [])}
    result = []
    for item in body["data"]:
        links = item["relationships"]
        version = (links.get("preReleaseVersion") or {}).get("data") or {}
        texts = (links.get("betaBuildLocalizations") or {}).get("data") or []
        result.append({
            "version": included.get(version.get("id"), {}).get("version", "?"),
            "build": item["attributes"]["version"],
            "state": item["attributes"]["processingState"],
            "notes": [included.get(t["id"], {}).get("whatsNew") for t in texts],
        })
    return result


def builds():
    for b in list_builds()[:8]:
        print(f"{b['version']} (build {b['build']}) {b['state']}")
        for text in b["notes"]:
            print("  What to Test:", text or "(empty)")


def next_build(version):
    existing = list_builds()
    if any(b["version"] == version for b in existing):
        fail(f"Version {version} is already on TestFlight. Raise MARKETING_VERSION in Config/App.xcconfig.")
    print(max((int(b["build"]) for b in existing if b["build"].isdigit()), default=0) + 1)


def profile():
    code, body = call(f"/v1/profiles?filter[name]={PROFILE.replace(' ', '%20')}")
    active = [p["attributes"] for p in body.get("data", []) if p["attributes"]["profileState"] == "ACTIVE"]
    if code != 200 or not active:
        fail(f"No active provisioning profile named “{PROFILE}” ({code}: {errors(body)})")
    os.makedirs(PROFILE_DIR, exist_ok=True)
    with open(os.path.join(PROFILE_DIR, active[0]["uuid"] + ".mobileprovision"), "wb") as out:
        out.write(base64.b64decode(active[0]["profileContent"]))
    print(f"Profile {PROFILE}: valid until {active[0]['expirationDate'][:10]}")


def notes(version):
    """The CHANGELOG.md entry of a version without its heading; None when there is none."""
    if not os.path.isfile(CHANGELOG):
        return None
    lines, found = [], False
    with open(CHANGELOG, encoding="utf-8") as file:
        for line in file:
            if line.startswith("## "):
                if found:
                    break
                found = line[3:].split()[:1] == [version]      # "## 0.5 — 2026-12-18"
            elif found:
                lines.append(line.rstrip("\n"))
    # An entry's wrapped lines are joined: TestFlight shows the text as typed.
    text, joined = "\n".join(lines).strip(), []
    for line in text.split("\n"):
        if line.startswith("  ") and joined:
            joined[-1] += " " + line.strip()
        else:
            joined.append(line)
    return "\n".join(joined) or None


def set_notes(version, build=None, wait=0):
    """Writes the version's CHANGELOG.md entry into "What to Test" of its build."""
    text = notes(version) or fail(f"CHANGELOG.md has no entry for {version}")
    if len(text) > NOTES_LIMIT:
        fail(f"The entry for {version} is {len(text)} characters; TestFlight takes {NOTES_LIMIT}.")
    app = app_id() or fail("No app record")
    query = (f"/v1/builds?filter[app]={app['id']}&filter[preReleaseVersion.version]={version}"
             "&sort=-uploadedDate&limit=1&include=betaBuildLocalizations")
    if build:
        query += f"&filter[version]={build}"
    name = f"{version} (build {build})" if build else version
    deadline = time.time() + wait * 60
    problem = "not listed yet"
    while True:
        code, body = call(query)
        if code != 200:
            fail(f"Could not look up the build ({code}: {errors(body)})")
        if body.get("data"):
            found = body["data"][0]
            existing = [i for i in body.get("included", []) if i["type"] == "betaBuildLocalizations"]
            if existing:
                results = [call(f"/v1/betaBuildLocalizations/{i['id']}", method="PATCH", payload={"data": {
                    "type": "betaBuildLocalizations", "id": i["id"], "attributes": {"whatsNew": text}}})
                    for i in existing]
            else:
                results = [call("/v1/betaBuildLocalizations", payload={"data": {
                    "type": "betaBuildLocalizations", "attributes": {"locale": "en-GB", "whatsNew": text},
                    "relationships": {"build": {"data": {"type": "builds", "id": found["id"]}}}}})]
            bad = [(code, body) for code, body in results if code not in (200, 201)]
            if not bad:
                print(f"What to Test: written for {version} (build {found['attributes'].get('version')}), "
                      f"{len(text)} characters")
                return 0
            problem = f"{bad[0][0]}: {errors(bad[0][1])}"
        if time.time() >= deadline:
            fail(f"What to Test was not written for {name}: {problem}. "
                 f"Later: python3 scripts/asc.py set-notes {version}")
        time.sleep(30)



if __name__ == "__main__":
    command, *args = sys.argv[1:] or [""]
    if command == "builds" and not args:
        builds()
    elif command == "next-build" and len(args) == 1:
        next_build(args[0])
    elif command == "profile" and not args:
        profile()
    elif command == "notes" and len(args) == 1:
        print(notes(args[0]) or fail(f"CHANGELOG.md has no entry for {args[0]}"))
    elif command == "set-notes" and len(args) == 3:
        set_notes(args[0], args[1], int(args[2]))
    else:
        fail(__doc__)
