"""
Business Central - test attaching a local PDF to a draft purchase invoice.

Runs three tests against ONE draft purchase invoice and prints the result:
  A. create the attachment WITHOUT content           (control - should work)
  B. create it WITH the PDF as base64 in one POST    (what the client asks)
  C. two steps: create, then upload the PDF bytes    (what the function app does)

Fill in the CONFIGURATION section, run it, and keep the printed output as
evidence. Test attachments are deleted at the end (set CLEAN_UP = False to
keep them and look at them in BC first).
"""

import base64

import requests

# ============================================================
# CONFIGURATION
# ============================================================

TENANT_ID = "<tenant-id>"
CLIENT_ID = "<client-id>"
CLIENT_SECRET = "<client-secret>"
ENVIRONMENT = "<bc-environment>"            # e.g. the UAT sandbox name
COMPANY_ID = "<bc-company-guid>"
INVOICE_ID = "<draft-purchase-invoice-guid>"

PDF_PATH = r"C:\full\path\to\test.pdf"      # a small PDF (~100 KB) is enough

CLEAN_UP = True                             # delete the test attachments at the end

# ============================================================

BASE = (f"https://api.businesscentral.dynamics.com/v2.0/{TENANT_ID}/{ENVIRONMENT}"
        f"/api/v2.0/companies({COMPANY_ID})")

token = requests.post(
    f"https://login.microsoftonline.com/{TENANT_ID}/oauth2/v2.0/token",
    data={"grant_type": "client_credentials", "client_id": CLIENT_ID,
          "client_secret": CLIENT_SECRET,
          "scope": "https://api.businesscentral.dynamics.com/.default"},
    timeout=60)
token.raise_for_status()
HEADERS = {"Authorization": f"Bearer {token.json()['access_token']}"}

# ---- the PDF and its base64 --------------------------------------------
pdf = open(PDF_PATH, "rb").read()                 # bytes
b64 = base64.b64encode(pdf).decode()              # text, for JSON
assert base64.b64decode(b64) == pdf, "base64 does not decode back to the file"
print(f"PDF: {len(pdf)} bytes, starts with %PDF: {pdf[:4] == b'%PDF'}")
print(f"base64: {len(b64)} chars, starts with {b64[:7]} (decodes back exactly)\n")

created = []          # attachment ids to clean up


def post_attachment(name, content=None):
    body = {"fileName": f"{name}.pdf",
            "parentType": "Purchase_x0020_Invoice",
            "parentId": INVOICE_ID}
    if content is not None:
        body["attachmentContent"] = content
    r = requests.post(f"{BASE}/documentAttachments", headers=HEADERS,
                      json=body, timeout=120)
    if r.ok:
        created.append(r.json()["id"])
    return r


def byte_size(attachment_id):
    r = requests.get(f"{BASE}/documentAttachments({attachment_id})",
                     headers=HEADERS, timeout=60)
    return r.json().get("byteSize") if r.ok else f"GET failed {r.status_code}"


# ---- A. control: no content --------------------------------------------
r = post_attachment("A-no-content")
print("A  POST without content:", r.status_code,
      "" if r.ok else r.text[:300])

# ---- B. one POST with the PDF as base64 --------------------------------
r = post_attachment("B-single-call", content=b64)
if r.ok:
    print("B  POST with base64 content:", r.status_code,
          "| byteSize:", byte_size(r.json()["id"]), "(file:", len(pdf), ")")
else:
    print("B  POST with base64 content:", r.status_code, r.text[:300])

# ---- C. two steps: POST, then PATCH the raw bytes -----------------------
r = post_attachment("C-two-step")
print("C1 POST without content:", r.status_code, "" if r.ok else r.text[:300])
if r.ok:
    att_id = r.json()["id"]
    p = requests.patch(f"{BASE}/documentAttachments({att_id})/attachmentContent",
                       headers={**HEADERS, "If-Match": "*",
                                "Content-Type": "application/octet-stream"},
                       data=pdf, timeout=120)
    print("C2 PATCH raw PDF bytes:", p.status_code,
          "| byteSize:", byte_size(att_id), "(file:", len(pdf), ")",
          "" if p.ok else p.text[:300])

# ---- clean up -----------------------------------------------------------
if CLEAN_UP:
    for att_id in created:
        d = requests.delete(f"{BASE}/documentAttachments({att_id})",
                            headers={**HEADERS, "If-Match": "*"}, timeout=60)
        print("deleted test attachment", att_id, "->", d.status_code)
else:
    print("\nTest attachments kept on the draft:", created)
