"""
Local test: can our app registration reach the client's SharePoint site?
Fill in the values below and run:  python test_sharepoint_hardcoded.py
Testing only - don't commit or share this file with the secret in it.
"""
import base64
import json
from urllib.parse import urlparse

import requests

TENANT_ID = "<tenant id>"
CLIENT_ID = "<client id>"
CLIENT_SECRET = "<client secret>"
SITE_URL = "https://duraserv.sharepoint.com/sites/Sandbox"
LIBRARY = "Vendors"     # library display name or URL name; "" = the site's main library
FOLDER = ""             # folder inside the library, e.g. "Invoices/2026"; "" = top level

GRAPH = "https://graph.microsoft.com/v1.0"


def get(url, token):
    r = requests.get(url, headers={"Authorization": f"Bearer {token}"}, timeout=60)
    if not r.ok:
        raise SystemExit(f"GET {url}\n-> {r.status_code}: {r.text}")
    return r


# 1. Token (client credentials)
r = requests.post(
    f"https://login.microsoftonline.com/{TENANT_ID}/oauth2/v2.0/token",
    data={"client_id": CLIENT_ID,
          "client_secret": CLIENT_SECRET,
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
site_url = urlparse(SITE_URL)
site = get(f"{GRAPH}/sites/{site_url.hostname}:{site_url.path.rstrip('/')}", token).json()
print(f"2. Site OK - {site['displayName']} ({site['id']})")

# 3. Document libraries
drives = get(f"{GRAPH}/sites/{site['id']}/drives", token).json()["value"]
print("3. Libraries:", [(d["name"], d["webUrl"]) for d in drives])
drive = next((d for d in drives if LIBRARY in (d["name"], d["webUrl"].rstrip("/").split("/")[-1])),
             None) if LIBRARY else get(f"{GRAPH}/sites/{site['id']}/drive", token).json()
if drive is None:
    raise SystemExit(f"Library '{LIBRARY}' not found")

# 4. Files in the folder
folder = FOLDER.strip("/")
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




USERNAME = "<integration user email>"
PASSWORD = "<password>"

r = requests.post(
    f"https://login.microsoftonline.com/{TENANT_ID}/oauth2/v2.0/token",
    data={"client_id": CLIENT_ID,
          "client_secret": CLIENT_SECRET,
          "username": USERNAME,
          "password": PASSWORD,
          "scope": "https://graph.microsoft.com/.default",
          "grant_type": "password"},
    timeout=60)
if not r.ok:
    raise SystemExit(f"Token failed -> {r.status_code}: {r.text}")
token = r.json()["access_token"]
payload = token.split(".")[1]
claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
print(f"1. Token OK - user {claims.get('upn')}, delegated permissions: {claims.get('scp')}")
