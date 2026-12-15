# iOS VoIP push: server tomonida nima kerak

Telefon qulflangan / ilova yopiq paytda qo'ng'iroq kelishi uchun SIP server (PBX) yoki uning oldidagi "push gateway" **APNs VoIP push** yuborishi shart. Buni ilovaning o'zi hal qila olmaydi — bu Apple'ning qoidasi.

## 1. Apple Developer tomonida (bir marta)

1. developer.apple.com → Identifiers → App ID `com.yourname.sipphone` (o'zingiznikiga almashtiring) → **Push Notifications** yoqing.
2. Keys → yangi kalit → **Apple Push Notifications service (APNs)** → `AuthKey_XXXXXX.p8` yuklab oling. Key ID va Team ID'ni yozib oling.
   (Muqobil: eski uslubdagi "VoIP Services Certificate" `.p12`.)
3. Xcode'da `SIPPhone-iOS` → Signing & Capabilities → Team tanlang. `Push Notifications` va `Background Modes → Voice over IP` allaqachon loyihada bor.

## 2. Token serverga qanday yetadi

Ilova REGISTER so'rovida tokenni yuboradi (Sozlamalar → SIP hisob → "Push usuli"):

**RFC 8599 (standart):**
```
Contact: <sip:1001@10.0.0.5:5060;pn-provider=apns;pn-param=TEAMID.com.yourname.sipphone.voip;pn-prid=3f9c…e1>
```
* Debug (Xcode'dan o'rnatilgan) build: `pn-provider=apns.dev` → APNs **sandbox**
* TestFlight / App Store: `pn-provider=apns` → APNs **production**

**Sarlavha usuli** (oddiyroq serverlar uchun):
```
X-Push-Token: 3f9c…e1
X-Push-Topic: com.yourname.sipphone.voip
X-Push-Env: sandbox | production
```

Token ilovaning "SIP hisob" ekranida ham ko'rinadi (nusxa olish mumkin).

## 3. Qo'ng'iroq kelganda server nima qiladi

```
Qo'ng'iroq qiluvchi ── INVITE ──► Server
                                  │ 1. foydalanuvchining push token'i bormi?
                                  │ 2. APNs'ga VoIP push (call_id, from_number, from_name)
                                  │ 3. 5–10 s kutadi: telefon REGISTER qiladi
                                  │ 4. INVITE'ni yangi kontaktga yuboradi
iPhone ◄──────────── INVITE ──────┘
```

Push payload (ilova shu kalitlarni o'qiydi):
```json
{
  "aps": {},
  "type": "call",
  "call_id": "a84b4c76e66710@pc33.example.com",
  "uuid": "0F8C5E0A-1E0D-4C38-9A54-3C5C2E6F7D11",
  "from_number": "1001",
  "from_name": "Alisher"
}
```
* `call_id` — INVITE'ning SIP Call-ID'si (push va INVITE'ni moslash uchun). Bo'lmasa, raqam bo'yicha moslanadi.
* Qo'ng'iroq qiluvchi javobdan oldin go'shakni qo'ysa: `"type": "cancel"` bilan yana push yuboring.
* INVITE'ga `X-Push-Call-Id: <uuid>` sarlavhasini qo'shsangiz, moslash 100% aniq bo'ladi.

APNs so'rovi sarlavhalari: `apns-push-type: voip`, `apns-topic: <bundle>.voip`, `apns-priority: 10`, `apns-expiration: 0`.

Sinov uchun tayyor skript: [`server/send_voip_push.py`](../server/send_voip_push.py)
```bash
pip install "httpx[http2]" "pyjwt[crypto]"
python3 server/send_voip_push.py --key AuthKey_ABC123.p8 --key-id ABC123 --team-id TEAMID \
  --topic com.yourname.sipphone.voip --token <TOKEN> --sandbox --from-number 1001 --from-name "Test"
```
Bu buyruq iPhone'ni (qulflangan bo'lsa ham) jiringlatadi — CallKit va PushKit to'g'ri ishlayotganini tekshirishning eng tez yo'li.

## 4. Mashhur serverlar uchun variantlar

| Server | Yechim |
|---|---|
| **Flexisip** (Linphone) | RFC 8599 ni to'liq qo'llaydi (`apns`, `apns.dev`). Eng kam sozlash talab qiladi. |
| **Kamailio / OpenSIPS** | `tsilo` (yoki OpenSIPS `mid_registrar` + `event_routing`) + `http_client` orqali push gateway'ga so'rov; REGISTER kelganda INVITE'ni qayta yuborish. Kamailio "push notifications" qo'llanmasidagi sxema. |
| **FreeSWITCH** | `mod_apn` — VoIP push yuboradi va REGISTER'ni kutadi. |
| **Asterisk** | Tayyor modul yo'q. Dialplan'da `Dial` dan oldin `System(send_voip_push.py …)` + `Wait(3)` yoki AGI skript; PJSIP endpoint'da `max_contacts=1`, `remove_existing=yes`. Token AOR kontakt URI'sidagi `pn-prid` dan olinadi. |
| **Tayyor PBX / provayder** | Provayder "mobile push" / "RFC 8599" ni qo'llashi kerak. Qo'llamasa — oraliq Kamailio yoki Flexisip proxy qo'ying. |

## 5. Push bo'lmasa nima bo'ladi

* Ilova **ochiq turganda** (oldingi planda) — oddiy SIP kabi ishlaydi, push kerak emas.
* Ilova fonda / ekran qulflangan — iOS socket'ni muzlatadi, qo'ng'iroq **kelmaydi**. Bu iOS'ning cheklovi; Apple 2020 yildan beri VoIP uchun fondagi doimiy socket'ni taqiqlagan.
* macOS'da bunday cheklov yo'q — ilova menyu bar'da yashab, doim qo'ng'iroq qabul qiladi.
