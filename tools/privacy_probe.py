#!/usr/bin/env python3
"""Read-only: can the API key see the app's App Privacy answers?"""
import sys, json
from asc_api import call
app = sys.argv[1]
for path in [f"/apps/{app}/dataUsages", f"/appDataUsages?filter[app]={app}", f"/apps/{app}/appDataUsages",
             f"/appDataUsagesPublishState?filter[app]={app}"]:
    try:
        r = call("GET", path + ("&" if "?" in path else "?") + "include=category,purpose,dataProtection&limit=200")
        print("OK", path, json.dumps(r)[:3000])
    except Exception as e:
        print("FAIL", path, e)
