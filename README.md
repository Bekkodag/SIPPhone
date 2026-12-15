# SIP-phone

macOS va iOS uchun ochiq kodli SIP softfon. Muallif: **Bek** ([@Bekkodag](https://github.com/Bekkodag)). [MicroSIP](https://www.microsip.org) dan ilhomlangan.

> **English:** SIP-phone by Bek ([@Bekkodag](https://github.com/Bekkodag)) is an open-source SIP softphone for **macOS and iOS** (UI in Uzbek, English, Russian and Spanish), inspired by the Windows softphone MicroSIP 3.23.5. One SwiftUI interface is shared by both platforms; calls run on [PJSIP](https://www.pjsip.org) 2.18. On iOS it uses CallKit (lock-screen calls) and PushKit VoIP push, or, for free personal installs without push, a background keep-alive mode. Multiple SIP accounts, call history, contacts, SIP MESSAGE chat, hold / transfer / conference / recording. Licensed under GPL-2.0-or-later. Documentation is in Uzbek.

**Bitta SwiftUI interfeysi** ikkala platformada, ostida **PJSIP 2.18**. iOS'da CallKit + PushKit: telefon qulflangan bo'lsa ham qo'ng'iroq keladi.

| | macOS 13+ | iOS 16+ |
|---|---|---|
| UI | SwiftUI (umumiy) + menyu bar | SwiftUI (umumiy) |
| Kiruvchi qo'ng'iroq | ringtone, bildirishnoma, oyna oldinga | CallKit (lock ekran, Bluetooth, CarPlay) |
| Fonda qo'ng'iroq | ha, doim | bepul hisob: "Fonda doimiy ulanish" rejimi; pullik hisob: VoIP push ([server talablari](docs/PUSH_SERVER.md)) |

> **Mac uchun tayyor ilova:** [Releases](https://github.com/Bekkodag/SIPPhone/releases/latest) dan DMG'ni yuklab oling — [o'rnatish yo'riqnomasi](docs/MAC_ORNATISH.md).
>
> **Dasturchi emasmisiz va 99$ to'lamoqchi emasmisiz?** → [docs/BEPUL_ORNATISH.md](docs/BEPUL_ORNATISH.md): bepul Apple ID bilan o'z iPhone'ingizga qadamma-qadam o'rnatish. Keyin pullik hisobga o'tsangiz: [docs/PULLIK_HISOB.md](docs/PULLIK_HISOB.md).

Batafsil tahlil va arxitektura: [docs/ANALYSIS.md](docs/ANALYSIS.md) · Loyiha holati va qolgan ishlar: [docs/HOLAT.md](docs/HOLAT.md)

## Imkoniyatlar

* **Bir nechta SIP hisob bir vaqtda** (MicroSIP'da bir vaqtda bittasi faol): har biri o'z holati bilan, asosiy hisob ⭐, terish ekranida chiquvchi hisobni tanlash
* SIP hisob: UDP / TCP / TLS, SRTP, STUN, ICE, proxy, auth ID, DNS SRV, keep-alive
* To'g'ridan-to'g'ri IP qo'ng'iroq (`user@192.168.1.10`) — MicroSIP "local account"
* Kodeklar: Opus, G.722, G.711 (PCMA/PCMU), GSM, Speex, iLBC — tartibini o'zgartirish
* **Video qo'ng'iroq** (H.264 — Grandstream GXV, Yealink va boshqa video telefonlar bilan): to'liq ekran video, o'z kamerangiz (PiP), kamerani yoqish/o'chirish/almashtirish, "video bilan" yoki "kamerasiz" javob berish, kamerani oldindan tekshirish (preview), HD 1280×720
* Qo'ng'iroq: hold, mute, DTMF (RFC 2833 / SIP INFO), blind va attended transfer, konferensiya, yozib olish (WAV), ko'p liniya
* DND / AA (avto javob) / FWD (yo'naltirish, kechikish bilan), call waiting, maks. qo'ng'iroqlar
* Qo'ng'iroqlar tarixi (MicroSIP bilan bir xil SQLite sxema), kontaktlar, sevimlilar, presence/BLF
* SIP MESSAGE chat, MWI (ovozli pochta hisoblagichi), call pickup va xizmat kodlari
* Interfeys tillari: **o'zbek, ingliz, rus, ispan** (tizim tiliga qarab)
* Diagnostika logi (Sozlamalar → Diagnostika) va "Fonda doimiy ulanish" rejimi (bepul Apple ID uchun)
* macOS: menyu bar, klaviatura yorliqlari, `sip:`/`tel:` havolalari

## Loyiha tuzilishi

```
SIPPhone/
├── project.yml                 XcodeGen spetsifikatsiyasi (SIPPhone.xcodeproj shundan yaratiladi)
├── Shared/                     ikkala platforma uchun umumiy kod
│   ├── Engine/                 SPSipEngine (Obj-C → PJSUA C API)
│   ├── Core/                   PhoneManager, CallIntegration, Tones
│   ├── Models/  Storage/       modellar, SQLite, Keychain
│   └── Views/                  SwiftUI ekranlar
├── iOS/                        CallKit, PushKit, App entry
├── macOS/                      ringtone/bildirishnoma, menyu bar, App entry
├── Vendor/PJSIP.xcframework    scripts/build-pjsip.sh bilan yaratiladi
├── server/send_voip_push.py    APNs VoIP push yuboruvchi (sinov / gateway uchun)
└── docs/                       tahlil va push server hujjatlari
```

## Build qilish

```bash
brew install xcodegen cmake
```
```bash
./scripts/build-pjsip.sh
```
```bash
xcodegen generate && open SIPPhone.xcodeproj
```

1. Imzolash: `cp Config/Local.xcconfig.example Config/Local.xcconfig` va unda `DEVELOPMENT_TEAM` (Xcode → Settings → Accounts dagi Team ID) hamda noyob `BUNDLE_ID_PREFIX` ni yozing. Bu fayl git'ga tushmaydi.
2. `SIPPhone-macOS` → Run — Mac'da ishlaydi.
3. `SIPPhone-iOS` → iPhone'ni ulang → Run. Push'ni tekshirish uchun: [docs/PUSH_SERVER.md](docs/PUSH_SERVER.md).
4. Ilovada: Sozlamalar → SIP hisob → server, login, parol → "Saqlash va ulanish". Status paneldagi nuqta yashil bo'lsa — ro'yxatdan o'tildi.

> Terminal'dan build: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme SIPPhone-macOS build` (bu Mac'da `xcode-select` Command Line Tools'ga qaratilgan).

**Simulyator haqida:** iOS simulyatorida tizim qo'ng'iroq oynasi (CallKit UI) yo'q, shuning uchun simulyatorda ilova o'zining qo'ng'iroq ekranidan foydalanadi. Haqiqiy iPhone'da CallKit ishlaydi. VoIP push faqat haqiqiy qurilmada keladi.

## Muallif

**Bek** — [github.com/Bekkodag](https://github.com/Bekkodag). Xato yoki taklif: [Issues](https://github.com/Bekkodag/SIPPhone/issues).

## Asoslangan loyihalar (GPL talabi bo'yicha qayd etiladi)

* **MicroSIP** — © 2011-2026 MicroSIP, www.microsip.org (GPL v2+). Ilovaning tuzilishi, qo'ng'iroq qoidalari va sozlamalari MicroSIP 3.23.5 manba kodidan olingan; kod Swift / Objective-C'da qayta yozilgan. "MicroSIP" nomi va logotipi ishlatilmagan.
* **PJSIP / pjproject** — © Teluu Inc., www.pjsip.org (GPL v2 yoki tijoriy litsenziya). `scripts/build-pjsip.sh` uni manbadan build qiladi; repoda PJSIP binarlari yo'q.
* **Opus** — Xiph.Org (BSD), PJSIP bilan birga build qilinadi.

## Litsenziya

GPL v2 yoki undan keyingi ([COPYING](COPYING)) — MicroSIP va PJSIP kabi. Tarqatishda manba kodi ochiq bo'lishi kerak; App Store'ga chiqarish uchun [docs/ANALYSIS.md §6](docs/ANALYSIS.md) ni o'qing.
