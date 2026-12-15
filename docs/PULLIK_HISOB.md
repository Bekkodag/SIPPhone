# Pullik Apple Developer hisobiga o'tish (99$/yil)

Bu hujjat keyinchalik pullik hisob olganingizda nima qilish kerakligini tushuntiradi. Hozircha bepul variant ishlatilmoqda ([BEPUL_ORNATISH.md](BEPUL_ORNATISH.md)).

## Nima o'zgaradi

| | Bepul (hozir) | Pullik |
|---|---|---|
| Ilova muddati | 7 kun | 1 yil (TestFlight: 90 kun) |
| Qulflangan ekranda qo'ng'iroq | "Fonda doimiy ulanish" (jim audio) | **VoIP push**: Apple telefonni o'zi uyg'otadi |
| Ilova surib yopilgan / telefon qayta yongan | qo'ng'iroq kelmaydi | **keladi** |
| Batareya | ko'proq sarflanadi | normal |
| Boshqa odamlarga berish | yo'q | TestFlight orqali (100 tagacha ichki tester), yoki App Store (GPL cheklovlariga qarang) |
| FreePBX'da sozlash | kerak emas | push skripti kerak (pastda) |

## 1-bosqich. Apple Developer Program'ga a'zo bo'lish

1. https://developer.apple.com/programs/enroll/ → Apple ID bilan kiring → **Individual** (jismoniy shaxs) tanlang → 99$ to'lang.
2. Tasdiqlash 1–2 kun olishi mumkin. Tasdiqlangach, sizga **Team ID** beriladi (10 belgili kod, masalan `AB12CD34EF`). Uni https://developer.apple.com/account sahifasida **Membership details** bo'limida ko'rasiz.

## 2-bosqich. Push kaliti (.p8) yaratish

1. https://developer.apple.com/account/resources/authkeys/list → **+**
2. Nom bering (masalan `SIPPhone Push`) → **Apple Push Notifications service (APNs)** ni belgilang → Continue → Register.
3. **Download**: `AuthKey_XXXXXXXXXX.p8` fayli bir marta yuklab olinadi. Uni yo'qotmang va hech kimga bermang.
4. **Key ID** ni (10 belgi) yozib oling.

## 3-bosqich. Xcode'da loyihani pullik hisobga o'tkazish

1. Xcode → Settings → Accounts → Apple ID'ingizda endi Personal Team'dan tashqari **pullik Team** ham ko'rinadi.
2. `SIPPhone.xcodeproj` → **SIPPhone-iOS** → **Signing & Capabilities** → **Team** = pullik Team.
3. **Build Settings** yorlig'i → qidiruvga `entitlements` yozing → **Code Signing Entitlements** qiymatini `iOS/SIPPhone-Push.entitlements` ga o'zgartiring.
   (Yoki `Config/Local.xcconfig` da `DEVELOPMENT_TEAM` ni yangi Team ID'ga o'zgartiring va `project.yml` da `SIPPhone-iOS` → `entitlements: path:` ni `iOS/SIPPhone-Push.entitlements` qilib `xcodegen generate` qiling.)
4. **▶ Run**, ilova telefonga o'rnatiladi.
5. Ilovada **Sozlamalar → SIP hisob** pastida "VoIP push token" maydonida uzun kod paydo bo'lishi kerak. Bu push ishlay boshlaganini bildiradi.
6. "Push usuli" = **RFC 8599** qoldiring.

## 4-bosqich. Push'ni FreePBX'siz tekshirish

Mac'da:
```bash
pip3 install "httpx[http2]" "pyjwt[crypto]"
```
```bash
python3 server/send_voip_push.py --key ~/AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --team-id AB12CD34EF --topic com.yourname.sipphone.voip --token <ilovadagi token> --sandbox --from-number 101 --from-name "Sinov"
```
Telefon qulflangan bo'lsa ham to'liq ekranda "Sinov" deb jiringlashi kerak. 20 soniyadan keyin o'zi to'xtaydi, chunki haqiqiy SIP qo'ng'iroq yo'q. Shunday bo'lsa, Apple tomoni to'liq ishlayapti.

`--sandbox` faqat Xcode'dan o'rnatilgan ilova uchun. TestFlight / App Store versiyasi uchun uni olib tashlang.

## 5-bosqich. FreePBX'ni push yuboradigan qilish

FreePBX (Asterisk) o'zi push yubora olmaydi, shuning uchun unga kichik qo'shimcha kerak. Ishlash tartibi:

```
Kimdir 101 ga qo'ng'iroq qiladi
   │
   ▼
FreePBX "predial hook" (extensions_custom.conf)
   │ 1. 101 ning ro'yxatdagi Contact'idan pn-prid (token) ni oladi
   │ 2. send_voip_push.py → Apple → iPhone uyg'onadi
   │ 3. iPhone qayta REGISTER qiladi (2–5 s)
   │ 4. hook yangi ro'yxatni kutadi (8 s gacha)
   ▼
Dial(PJSIP/101) → iPhone'da CallKit jiringlaydi
```

Kerak bo'ladigan sozlamalar:

* **Extension → Advanced:** `Max Contacts` = 3, `Remove Existing` = Yes, `Qualify Frequency` = 0 (push bilan uxlab yotgan telefonga OPTIONS yuborilmasin).
* **Settings → Asterisk SIP Settings → PJSIP:** `Registration Expires` max ≥ 3600 (telefon uxlab yotganda ro'yxat uzoqroq saqlansin).
* Serverga `send_voip_push.py`, `.p8` kalit va `extensions_custom.conf` ga hook qo'shiladi.

> ⚠️ Bu bosqichdagi FreePBX hook skripti hali yozilmagan, chunki uni pullik hisob va haqiqiy iPhone bilan birga sinash kerak. Pullik hisob olganingizda yozing: FreePBX versiyangizga moslab yozib, sinab beraman.

## 6-bosqich. Bepul rejimni o'chirish

Push ishlagach, ilovada **Sozlamalar → Qo'ng'iroqlarni boshqarish → "Fonda doimiy ulanish"** ni o'chiring. Endi batareya tejaladi, qo'ng'iroqni esa Apple push orqali uyg'otadi.

## Muammolar

| Belgisi | Sabab |
|---|---|
| Token maydoni bo'sh | Entitlements fayli `SIPPhone-Push.entitlements` ga o'zgartirilmagan yoki Team pullik emas |
| `send_voip_push.py` → `400 BadDeviceToken` | `--sandbox` kerak (Xcode build) yoki aksincha olib tashlash kerak (TestFlight) |
| `403 InvalidProviderToken` | Key ID / Team ID / .p8 mos emas |
| `400 DeviceTokenNotForTopic` | `--topic` bundle ID + `.voip` bo'lishi kerak |
| Push keladi, lekin "Sinov" 20 s jiringlab o'chadi | Bu normal (4-bosqich). Haqiqiy qo'ng'iroqda FreePBX INVITE yuborishi kerak (5-bosqich) |
