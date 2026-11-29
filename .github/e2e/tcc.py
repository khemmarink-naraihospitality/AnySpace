"""Try to give AnySpace the privacy permissions a person grants on a real Mac (Screen
Recording, Accessibility, Input Monitoring) by writing the TCC database given as argv[1].
Only for throwaway test machines; on a real Mac, macOS asks the person."""
import sqlite3, sys, time
BID = "com.naraihospitality.anyspace"
SERVICES = ["kTCCServiceScreenCapture", "kTCCServiceAccessibility", "kTCCServiceListenEvent", "kTCCServicePostEvent"]
db = sqlite3.connect(sys.argv[1])
cols = [r[1] for r in db.execute("PRAGMA table_info(access)")]
for svc in SERVICES:
    row = {"service": svc, "client": BID, "client_type": 0, "auth_value": 2, "auth_reason": 4,
           "auth_version": 1, "csreq": None, "policy_id": None, "indirect_object_identifier_type": 0,
           "indirect_object_identifier": "UNUSED", "indirect_object_code_identity": None, "flags": 0,
           "last_modified": int(time.time()), "pid": None, "pid_version": None, "boot_uuid": "UNUSED",
           "last_reminded": 0}
    db.execute(f"INSERT OR REPLACE INTO access ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})",
               [row.get(c) for c in cols])
db.commit()
print("granted", len(SERVICES), "services in", sys.argv[1])
