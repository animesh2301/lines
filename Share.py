"""
Local test: can our app registration reach the client's SharePoint site?

Set these before running (PowerShell: $env:SP_TENANT_ID = "..."):
  SP_TENANT_ID      client's Entra tenant id
  SP_CLIENT_ID      app registration (client) id
  SP_CLIENT_SECRET  app registration secret
  SP_SITE_URL       e.g. https://contoso.sharepoint.com/sites/DocSolutions
  SP_LIBRARY        optional - document library name (default: the site's main one)
  SP_FOLDER         optional - folder path inside the library, e.g. Invoices/2026

Run:  python test_sharepoint_connection.py
"""
import base64
import json
import os
from urllib.parse import urlparse

import requests

GRAPH = "https://graph.microsoft.com/v1.0"


def get(url, token):
    r = requests.get(url, headers={"Authorization": f"Bearer {token}"}, timeout=60)
    if not r.ok:
        raise SystemExit(f"GET {url}\n-> {r.status_code}: {r.text}")
    return r


# 1. Token (client credentials)
r = requests.post(
    f"https://login.microsoftonline.com/{os.environ['SP_TENANT_ID']}/oauth2/v2.0/token",
    data={"client_id": os.environ["SP_CLIENT_ID"],
          "client_secret": os.environ["SP_CLIENT_SECRET"],
          "scope": "https://graph.microsoft.com/.default",
          "grant_type": "client_credentials"},
    timeout=60)
if not r.ok:
    raise SystemExit(f"Token failed -> {r.status_code}: {r.text}")
token = r.json()["access_token"]
payload = token.split(".")[1]
roles = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4))).get("roles")
print(f"1. Token OK - permissions in token: {roles}")

# 2. Site
site_url = urlparse(os.environ["SP_SITE_URL"])
site = get(f"{GRAPH}/sites/{site_url.hostname}:{site_url.path.rstrip('/')}", token).json()
print(f"2. Site OK - {site['displayName']} ({site['id']})")

# 3. Document libraries
drives = get(f"{GRAPH}/sites/{site['id']}/drives", token).json()["value"]
print("3. Libraries:", [d["name"] for d in drives])
library = os.environ.get("SP_LIBRARY")
drive = next((d for d in drives if d["name"] == library), None) if library else \
    get(f"{GRAPH}/sites/{site['id']}/drive", token).json()
if drive is None:
    raise SystemExit(f"Library '{library}' not found")

# 4. Files in the folder
folder = os.environ.get("SP_FOLDER", "").strip("/")
path = f"root:/{folder}:/children" if folder else "root/children"
items = get(f"{GRAPH}/drives/{drive['id']}/{path}?$top=20", token).json()["value"]
print(f"4. '{drive['name']}/{folder}' - first {len(items)} item(s):")
for i in items:
    kind = "folder" if "folder" in i else f"{i.get('size')} bytes"
    print(f"   {i['name']}  ({kind}, modified {i['lastModifiedDateTime']})")

# 5. Download the first file, to prove we can read content
first = next((i for i in items if "file" in i), None)
if first:
    content = get(f"{GRAPH}/drives/{drive['id']}/items/{first['id']}/content", token).content
    with open(first["name"], "wb") as f:
        f.write(content)
    print(f"5. Downloaded '{first['name']}' ({len(content)} bytes) to this folder")
else:
    print("5. No file in this folder to test a download")
