#!/usr/bin/env python3
"""Submit a version for App Review with the App Store Connect API.
Only run on the owner's explicit OK (he said «ارفع وابعث لابل» for 1.1 on 5 Dec 2026).

usage: submit_review.py <app id> <version> <whats-new json file> [min build number]
- creates the App Store version if missing
- waits until the uploaded build of that version is processed
- attaches the build, sets "What's New" for every localization, submits for review
"""
import json, sys, time
import asc_api
from asc_api import call

app_id, version, notes_file = sys.argv[1], sys.argv[2], sys.argv[3]
notes = json.load(open(notes_file, encoding="utf-8"))  # {"ar": "...", "en": "..."}
min_build = int(sys.argv[4]) if len(sys.argv) > 4 else 0


def refresh():
    asc_api.TOKEN = asc_api.token()


def get_version():
    r = call("GET", f"/apps/{app_id}/appStoreVersions?filter[platform]=IOS&filter[versionString]={version}")
    return r["data"][0] if r["data"] else None


v = get_version()
if not v:
    v = call("POST", "/appStoreVersions", {"data": {"type": "appStoreVersions",
             "attributes": {"platform": "IOS", "versionString": version},
             "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
    print("created version", version)
print("version", version, v["attributes"].get("appStoreState"))

build = None
for i in range(80):  # up to ~40 minutes
    refresh()
    r = call("GET", f"/builds?filter[app]={app_id}&filter[preReleaseVersion.version]={version}"
                    "&sort=-uploadedDate&limit=1")
    if r["data"]:
        b = r["data"][0]
        state = b["attributes"]["processingState"]
        print("build", b["attributes"]["version"], state)
        if int(b["attributes"]["version"]) < min_build:
            print("waiting for build", min_build)
        elif state == "VALID":
            build = b
            break
        elif state in ("FAILED", "INVALID"):
            sys.exit("build processing failed")
    else:
        print("no build yet")
    time.sleep(30)
if not build:
    sys.exit("build not processed in time")

refresh()
call("PATCH", f"/appStoreVersions/{v['id']}", {"data": {"type": "appStoreVersions", "id": v["id"],
     "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
print("attached build", build["attributes"]["version"])

for loc in call("GET", f"/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]:
    code = loc["attributes"]["locale"]
    text = notes["ar"] if code.startswith("ar") else notes["en"]
    call("PATCH", f"/appStoreVersionLocalizations/{loc['id']}", {"data": {
        "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"whatsNew": text}}})
    print("whats new set for", code)

# Reuse an open (not yet submitted) review submission if one exists.
subs = call("GET", f"/reviewSubmissions?filter[app]={app_id}&filter[platform]=IOS"
                   "&filter[state]=READY_FOR_REVIEW")["data"]
sub = subs[0] if subs else call("POST", "/reviewSubmissions", {"data": {"type": "reviewSubmissions",
      "attributes": {"platform": "IOS"},
      "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
call("POST", "/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
     "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
     "appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
call("PATCH", f"/reviewSubmissions/{sub['id']}", {"data": {"type": "reviewSubmissions", "id": sub["id"],
     "attributes": {"submitted": True}}})
print("SUBMITTED", version, "for review")
