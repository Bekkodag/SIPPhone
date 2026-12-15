#!/usr/bin/env python3
"""
SIPPhone — APNs VoIP push sender (reference implementation, GPL-2.0-or-later).

Your SIP server / push gateway calls this (or does the same in its own language)
when an INVITE arrives for a user whose phone is registered with a push token.

Requirements:  pip install "httpx[http2]" "pyjwt[crypto]"

Usage:
  python3 send_voip_push.py --key AuthKey_ABC123.p8 --key-id ABC123 --team-id TEAMID \
      --topic com.yourname.sipphone.voip --token <hex device token> --sandbox \
      --from-number 1001 --from-name "Alisher" --call-id <SIP Call-ID>

  --sandbox  for Debug builds run from Xcode; omit it for TestFlight / App Store builds.
  --cancel   tells the phone the caller hung up before the call was answered.
"""
import argparse, json, time, uuid
import httpx, jwt


def make_jwt(key_path: str, key_id: str, team_id: str) -> str:
    with open(key_path) as f:
        key = f.read()
    return jwt.encode({"iss": team_id, "iat": int(time.time())}, key, algorithm="ES256", headers={"kid": key_id})


def send(args) -> int:
    host = "https://api.sandbox.push.apple.com" if args.sandbox else "https://api.push.apple.com"
    payload = {
        "aps": {},                       # VoIP pushes need no alert; the app shows CallKit
        "type": "cancel" if args.cancel else "call",
        "call_id": args.call_id or "",
        "uuid": args.uuid or str(uuid.uuid4()),
        "from_number": args.from_number,
        "from_name": args.from_name or "",
    }
    headers = {
        "authorization": f"bearer {make_jwt(args.key, args.key_id, args.team_id)}",
        "apns-topic": args.topic,        # <bundle id>.voip
        "apns-push-type": "voip",
        "apns-priority": "10",
        "apns-expiration": "0",          # do not store: a late call push is useless
    }
    with httpx.Client(http2=True, timeout=10) as c:
        r = c.post(f"{host}/3/device/{args.token}", headers=headers, content=json.dumps(payload))
    print(r.status_code, r.text or "OK", r.headers.get("apns-id", ""))
    return 0 if r.status_code == 200 else 1


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--key", required=True, help="APNs auth key (.p8)")
    p.add_argument("--key-id", required=True)
    p.add_argument("--team-id", required=True)
    p.add_argument("--topic", required=True, help="bundle id + .voip, e.g. com.yourname.sipphone.voip")
    p.add_argument("--token", required=True, help="VoIP device token (hex), shown in the app's account screen")
    p.add_argument("--sandbox", action="store_true")
    p.add_argument("--from-number", default="unknown")
    p.add_argument("--from-name")
    p.add_argument("--call-id")
    p.add_argument("--uuid")
    p.add_argument("--cancel", action="store_true")
    raise SystemExit(send(p.parse_args()))
