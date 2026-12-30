"""
Local test for library-only access (Lists.SelectedOperations.Selected).
Fill in the values and run:  python test_sharepoint_library.py
Testing only - don't commit or share this file with the secret in it.

Steps:
  1. token                     4. download the first file
  2. open the library          5. WRITE_TEST: upload a test PDF to
  3. list the library's columns   Vendors/VEND-TEST/PINV-TEST/PINV-TEST.pdf
     (display name -> internal    and set its metadata (FIELDS)
      name, for FIELDS below)
"""
import base64
import json

import requests

TENANT_ID = "<tenant id>"
CLIENT_ID = "<client id>"
CLIENT_SECRET = "<client secret>"
SITE_ID = "<site id>"           # e.g. duraserv.sharepoint.com,<guid>,<guid>
LIST_ID = "<list id>"           # the library's list id
FOLDER = "Vendors"              # folder to list in step 4; "" = top level
WRITE_TEST = False              # True = upload the test file + set metadata

# Metadata for the test file: column INTERNAL name (from step 3) -> value.
# Replace the keys with the internal names step 3 prints.
FIELDS = {
    "BC_x0020_User_x0020_ID": "Continuflow",     # BC User ID
    "Vendor_x0020_No": "VEND-TEST",               # Vendor No
    "Vendor_x0020_Name": "Test Vendor",           # Vendor Name
    "InvoiceNo": "TEST-INV-001",                  # InvoiceNo
}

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

# 2. The library (straight to the list - no site-level read needed)
drive = call("GET", f"{GRAPH}/sites/{SITE_ID}/lists/{LIST_ID}/drive", token).json()
print(f"2. Library OK - {drive['name']} ({drive['webUrl']})")

# 3. The library's columns: display name -> internal name (use in FIELDS)
cols = call("GET", f"{GRAPH}/sites/{SITE_ID}/lists/{LIST_ID}/columns", token).json()["value"]
print("3. Columns (display name -> internal name, type):")
for c in cols:
    if c.get("readOnly") or c.get("hidden"):
        continue
    kind = next((k for k in ("text", "choice", "lookup", "personOrGroup", "number",
                             "dateTime", "boolean") if k in c), "other")
    print(f"   {c['displayName']}  ->  {c['name']}  ({kind})")

# 4. Files in the folder
folder = FOLDER.strip("/")
path = f"root:/{folder}:/children" if folder else "root/children"
items = call("GET", f"{GRAPH}/drives/{drive['id']}/{path}?$top=20", token).json()["value"]
print(f"4. '{drive['name']}/{folder}' - first {len(items)} item(s):")
for i in items:
    kind = "folder" if "folder" in i else f"{i.get('size')} bytes"
    print(f"   {i['name']}  ({kind}, modified {i['lastModifiedDateTime']})")

# 5. Write test: upload as the integration will, then set the metadata
if WRITE_TEST:
    test_path = "Vendors/VEND-TEST/PINV-TEST/PINV-TEST.pdf"
    up = call("PUT", f"{GRAPH}/drives/{drive['id']}/root:/{test_path}:/content",
              token, data=b"%PDF-1.4 integration test file").json()
    print(f"5. Uploaded - {up['webUrl']}")
    fields = call("PATCH", f"{GRAPH}/drives/{drive['id']}/items/{up['id']}"
                           f"/listItem/fields", token, json=FIELDS).json()
    print("   Metadata PATCH sent")

    # 6. Read the file's metadata back from SharePoint to confirm it was saved
    stored = call("GET", f"{GRAPH}/drives/{drive['id']}/items/{up['id']}"
                         f"/listItem/fields", token).json()
    print("6. Metadata in SharePoint (sent -> stored):")
    for name, value in FIELDS.items():
        mark = "OK" if str(stored.get(name)) == str(value) else "MISMATCH"
        print(f"   {mark:8} {name}: {value!r} -> {stored.get(name)!r}")
