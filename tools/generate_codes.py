"""Creates one-time install codes in the Realtime Database and prints them.

Setup (once):
  pip install firebase-admin
  Set DB_URL below to your Realtime Database URL.
  Firebase console -> Project settings -> Service accounts -> Generate new
  private key -> save as serviceAccount.json next to this file.
  KEEP THAT FILE PRIVATE (never commit it, never ship it in the app).

Usage:
  python generate_codes.py 5 "Shop name"      # 5 codes for a customer
To block a code later: open it under licenses in the Firebase console and set revoked = true.
To move a customer to a new PC: set used = false and delete machineId.
"""
import secrets, sys
import firebase_admin
from firebase_admin import credentials, db

DB_URL = "https://techinarepair-default-rtdb.firebaseio.com"
import datetime

ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O/1/I confusion

def new_code():
    raw = "".join(secrets.choice(ALPHABET) for _ in range(16))
    return raw, "-".join(raw[i:i + 4] for i in range(0, 16, 4))

firebase_admin.initialize_app(credentials.Certificate("serviceAccount.json"), {"databaseURL": DB_URL})
count = int(sys.argv[1]) if len(sys.argv) > 1 else 1
customer = sys.argv[2] if len(sys.argv) > 2 else ""
for _ in range(count):
    raw, pretty = new_code()
    db.reference("licenses/" + raw).set({
        "used": False,
        "customer": customer,
        "createdAt": datetime.datetime.utcnow().isoformat() + "Z",
    })
    print(pretty)
