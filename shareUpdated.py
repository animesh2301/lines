"""
Local test for library-only access (Lists.SelectedOperations.Selected).
Needs the site id and the Vendors list id from the client's admin (the ids
used in their permission grant). Fill in the values and run:
    python test_sharepoint_library.py
Testing only - don't commit or share this file with the secret in it.
"""
import base64
import json

import requests

TENANT_ID = "<tenant id>"
CLIENT_ID = "<client id>"
CLIENT_SECRET = "<client secret>"
SITE_ID = "<site id>"           # e.g. duraserv.sharepoint.com,<guid>,<guid>
LIST_ID = "<vendors list id>"   # the Vendors library's list id
FOLDER = ""                     # folder inside Vendors; "" = top level
WRITE_TEST = False              # True = also create a test folder and upload a file

GRAPH = "https://graph.microsoft.com/v1.0"


def call(method, url, token, **kwargs):
    r = requests.request(method, url, headers={"Authorization": f"Bearer {token}"},
                         timeout=60, **kwargs)
    if not r.ok:
        raise SystemExit(f"{method} {url}\n-> {r.status_code}: {r.text}")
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

# 2. The Vendors library (straight to the list - no site-level read needed)
drive = call("GET", f"{GRAPH}/sites/{SITE_ID}/lists/{LIST_ID}/drive", token).json()
print(f"2. Library OK - {drive['name']} ({drive['webUrl']})")

# 3. Files in the folder
folder = FOLDER.strip("/")
path = f"root:/{folder}:/children" if folder else "root/children"
items = call("GET", f"{GRAPH}/drives/{drive['id']}/{path}?$top=20", token).json()["value"]
print(f"3. '{drive['name']}/{folder}' - first {len(items)} item(s):")
for i in items:
    kind = "folder" if "folder" in i else f"{i.get('size')} bytes"
    print(f"   {i['name']}  ({kind}, modified {i['lastModifiedDateTime']})")

# 4. Download the first file, to prove we can read content
first = next((i for i in items if "file" in i), None)
if first:
    content = call("GET", f"{GRAPH}/drives/{drive['id']}/items/{first['id']}/content",
                   token).content
    with open(first["name"], "wb") as f:
        f.write(content)
    print(f"4. Downloaded '{first['name']}' ({len(content)} bytes) to this folder")
else:
    print("4. No file in this folder to test a download")

# 5. Write test: create a folder and upload a small file into it
if WRITE_TEST:
    parent = f"root:/{folder}:" if folder else "root"
    new = call("POST", f"{GRAPH}/drives/{drive['id']}/{parent}/children", token,
               json={"name": "integration-test", "folder": {},
                     "@microsoft.graph.conflictBehavior": "rename"}).json()
    print(f"5. Folder created - {new['name']} ({new['webUrl']})")
    up = call("PUT", f"{GRAPH}/drives/{drive['id']}/items/{new['id']}:/test.txt:/content",
              token, data=b"Integration write test").json()
    print(f"   File uploaded - {up['name']} ({up['size']} bytes)")
