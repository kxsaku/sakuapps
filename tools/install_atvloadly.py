"""Install SakuApps on the iPhone through atvloadly (same path as the web UI's 'From source' install)."""
import json, sys, urllib.request, websocket
B = "http://127.0.0.1:5533"
get = lambda p: json.load(urllib.request.urlopen(B + p, timeout=90))
prev = get("/api/sources/preview?kind=github&url=kxsaku/sakuapps")["data"]
build = prev["builds"][0]
print("build:", build["id"], build["name"], build["date"])
dev = get("/api/devices")["data"][0]
acct = next(iter(get("/api/accounts")["data"]))
payload = {
    "ID": 0, "ipa_name": build["name"], "ipa_path": build["download_url"], "device": dev["mac_addr"],
    "device_class": dev["device_class"], "udid": dev["udid"], "account": acct, "password": "",
    "icon": "", "bundle_identifier": "com.saku.sakuapps", "version": build["version"], "custom_name": "",
    "remove_extensions": False, "custom_identifier": "", "custom_icon_path": "", "signing_mode": "apple_id",
    "signing_identity_id": 0, "allow_missing_entitlements": False, "revoke_certificate_serial": "",
    "source": {"kind": "github", "url": "kxsaku/sakuapps", "filter": build["filter"], "prerelease": False,
               "auto_update": True, "build_id": build["id"]},
}
ws = websocket.create_connection("ws://127.0.0.1:5533/ws/install", timeout=600)
ws.send(json.dumps({"t": 1, "d": json.dumps(payload)}))
while True:
    m = ws.recv()
    if "sealing regular file" in m: continue
    print(m.rstrip()[:300], flush=True)
    if "Installation Succeeded" in m: print("RESULT: OK"); break
    if "Installation Failed" in m: print("RESULT: FAILED"); sys.exit(1)
