# MicroSIP 3.23.5 tahlili va macOS/iOS portining arxitekturasi

## 1. MicroSIP nimadan iborat

MicroSIP — Windows uchun yozilgan SIP softfon. Manba kodi ~28 000 qator C++ (MFC), 233 fayl.

| Qatlam | Fayllar | Vazifasi |
|---|---|---|
| SIP/media yadro | `mainDlg.cpp` (6 222 qator) | PJSUA (PJSIP) ni yaratish (`PJCreateRaw`), transportlar (UDP/TCP/TLS), hisob (`PJAccountConfig`, `PJAccountAddRaw`), kodeklar (`PJAudioCodecs`), barcha `on_*` callback'lar (`on_reg_state2`, `on_incoming_call`, `on_call_state`, `on_call_media_state`, `on_pager2`, `on_mwi_info`, `on_call_transfer_*`, `on_dtmf_digit`, `on_buddy_state`) |
| Sozlamalar | `settings.cpp/.h`, `global.h` | `AccountSettings` (≈150 maydon) va `Account` (23 maydon) — `microsip.ini` faylida |
| Ma'lumotlar | `Data/Database.cpp`, `CallsRepository`, `ContactsRepository` | SQLite: `call_log` jadvali (1000 ta yozuv cheklovi), kontaktlar XML'da |
| UI (Windows-only) | `Dialer.cpp`, `Calls.cpp`, `Contacts.cpp`, `MessagesDlg.cpp`, `RinginDlg.cpp`, `AccountDlg.cpp`, `SettingsDlg.cpp`, `Transfer.cpp`, `ShortcutsDlg.cpp` … | MFC dialoglar, tray ikonka, jumplist, HID garnitura, WebView2 |
| Windows API | `MMNotificationClient.h`, `Hid.cpp`, `jumplist.cpp`, `VisualStylesXP.cpp`, `atlrx.h` | Audio qurilma o'zgarishi, USB garnitura tugmalari, Windows 7 jumplist, regex |

**Xulosa:** MicroSIP'ning "miyasi" — PJSIP. UI va OS bilan bog'liq kodning deyarli hammasi MFC/Win32 bo'lgani uchun Apple platformalarida to'g'ridan-to'g'ri kompilyatsiya qilib bo'lmaydi. Shuning uchun port qilish strategiyasi: **PJSIP'ni saqlab qolish, uning ustidagi mantiqni (qoidalar, sozlamalar, tarix) qayta yozish, UI'ni SwiftUI'da yangidan qurish.**

## 2. Kiruvchi qo'ng'iroq qoidalari (asl kod → port)

`on_incoming_call` / `CmainDlg::onIncomingCall` dagi mantiq to'liq ko'chirildi (`PhoneManager.handleIncoming`):

1. Shu raqam bilan allaqachon suhbat bo'lsa → `486 Busy` ("Already in call with this contact")
2. `callWaiting` o'chiq va boshqa qo'ng'iroq bor yoki `maxConcurrentCalls` oshsa → `486`
3. `denyIncoming = all` yoki `button` + DND → `486`
4. Forwarding (`forwarding = all|button` + FWD) → `302 Moved` + `Contact`, kechikish bilan ham
5. Auto answer (`autoAnswer = all|button` + AA, yoki `X-Auto-Answer` sarlavhasi) → `autoAnswerDelay` dan keyin javob
6. Aks holda — jiringlash (`180 Ringing`), iOS'da CallKit, macOS'da ringtone + bildirishnoma

## 3. Funksiyalar xaritasi

| MicroSIP | SIP-phone (macOS + iOS) |
|---|---|
| `PJCreateRaw` | `SPSipEngine -startWithConfig:` |
| `PJAccountConfig` / `PJAccountAddRaw` | `SPSipEngine -setAccount:` (`buildAccountConfig`) |
| `PJAccountAddLocal` (IP-to-IP) | `pjsua_acc_add_local` — `sip:user@192.168.1.10` ga to'g'ridan-to'g'ri qo'ng'iroq |
| `PJAudioCodecs` (tartib, o'chirish) | `applyAudioCodecOrder:` + Sozlamalar → Audio |
| Hold / Transfer / Attended transfer / Conference | `setHold`, `transferCall`, `attendedTransferCall`, `conferenceAll` |
| DTMF (auto / RFC2833 / SIP INFO) | `sendDTMF:method:` |
| Yozib olish (`recorder`) | `startRecordingCall:toFile:` → `Documents/Recordings/*.wav` |
| SIP MESSAGE chat (`MessagesDlg`) | `sendMessage:to:` + "Xabarlar" bo'limi |
| Presence / BLF (`Subscribe`) | `subscribeBuddy:` — kontaktda "Holatni kuzatish" |
| MWI (ovozli pochta) | `mwi` + status paneldagi VM hisoblagichi |
| `OnTimerNetworkChange` (Win IP change) | `NWPathMonitor` → `pjsua_handle_ip_change` |
| `call_log` SQLite (1000 qator) | Aynan shu sxema (`Database.swift`) |
| `microsip.ini` | `UserDefaults` (JSON) + parol Keychain'da |
| Tray ikonka | macOS `MenuBarExtra` |
| `RinginDlg` | iOS: CallKit (lock ekran), macOS: ringtone + bildirishnoma + oyna |
| Buyruq qatori `microsip.exe 123` | macOS `sip:`/`tel:`/`callto:` URL sxemalari |
| DND / AA / FWD tugmalari | Dialer'dagi chiplar + menyu bar |
| Ko'p hisob (`Account1..N`, bir vaqtda bittasi faol) | Ko'p hisob, **hammasi bir vaqtda** ro'yxatdan o'tadi; asosiy hisob ⭐ va terishda tanlash |
| Video (`_GLOBAL_VIDEO`, H.264/VP8, alohida oyna) | Video qo'ng'iroq: H.264, qo'ng'iroq ekranida to'liq ekran video + o'z kamerangiz (PiP), kamera yoqish/o'chirish/almashtirish |
| `langpack.cpp` (tarjima fayllari) | String Catalog: o'zbek, ingliz, rus, ispan |
| Feature codes (pickup `**`) | Sozlamalar → Xizmat kodlari |

**Ko'chirilmagan (Windows-ga xos yoki keyingi bosqich):** WebView2 asosidagi "users directory", HID garnitura (USB HID API), Windows jumplist, import/eksport (CSV).

## 4. Yangi arxitektura

```
┌──────────────────────────── SwiftUI (umumiy, Shared/Views) ───────────────────────────┐
│ RootView: Status panel + Tab (Terish | Qo'ng'iroqlar | Kontaktlar | Xabarlar | Sozlamalar)│
│ CallView (kiruvchi / faol qo'ng'iroq), TransferSheet, ChatView, AccountView …           │
└───────────────────────────────▲────────────────────────────────────────────────────────┘
                                │ @Published
┌───────────────────────────────┴──────────────── PhoneManager (Shared/Core) ─────────────┐
│ qoidalar (DND/AA/FWD/busy), tarix, kontaktlar, xabarlar, push-qo'ng'iroqlarni moslash    │
└──────▲───────────────────────────────▲───────────────────────────────▲──────────────────┘
       │ CallIntegration protokoli      │ SPSipEngineDelegate           │ SQLite / Keychain
┌──────┴────────────────┐   ┌──────────┴───────────────┐       ┌───────┴────────┐
│ iOS: CallKitIntegration│   │ SPSipEngine (Obj-C)      │       │ Database.swift │
│      PushKitManager    │   │  → PJSUA C API           │       │ SettingsStore  │
│ macOS: DesktopCall…    │   │  PJSIP.xcframework 2.18  │       └────────────────┘
└────────────────────────┘   └──────────────────────────┘
```

* **Bitta UI kodi** ikkala platformada (`Shared/Views`). Platforma farqlari faqat `#if os(iOS)` bilan kichik modifikatorlarda.
* **PJSIP 2.18** — rasmiy `build/apple/build-xcframework.sh` bilan iOS (qurilma + simulyator) va macOS (arm64 + x86_64) uchun bitta XCFramework. Ichida: Opus, G.722, G.711, GSM, Speex, iLBC; TLS — Apple Network framework; SRTP (SDES); video (VideoToolbox H.264).
* **Threading:** PJSIP callback'lari o'z thread'larida keladi → `SPSipEngine` ularni ObjC obyektlarga aylantirib main queue'ga yuboradi (MicroSIP'dagi `PostMessage(UM_ON_…)` ning o'rnida).

## 5. iOS: ekran qulflangan holda qo'ng'iroq qabul qilish

iOS ilovani fonga o'tganda to'xtatadi, SIP socket'i esa o'ladi. Apple'ning yagona ruxsat bergan yo'li — **PushKit VoIP push + CallKit**:

1. Ilova ishga tushganda `PKPushRegistry` dan VoIP token oladi.
2. Token REGISTER so'rovida serverga yuboriladi — RFC 8599: `Contact: <sip:user@ip;pn-provider=apns;pn-param=TEAMID.bundle.voip;pn-prid=TOKEN>` (yoki `X-Push-Token` sarlavhasi).
3. Kimdir qo'ng'iroq qilganda **server** APNs'ga VoIP push yuboradi.
4. iOS ilovani uyg'otadi (qulflangan ekranda ham, ilova yopilgan bo'lsa ham). `PushKitManager` **darhol** `CXProvider.reportNewIncomingCall` chaqiradi — telefon to'liq ekranli qo'ng'iroq UI bilan jiringlaydi.
5. Shu payt PJSIP ishga tushadi, qayta REGISTER qiladi; server INVITE'ni yangi ro'yxatga yuboradi.
6. INVITE `call_id` (yoki raqam) bo'yicha push-qo'ng'iroqqa bog'lanadi. Foydalanuvchi INVITE kelmasdan "Javob" bossa ham — INVITE kelishi bilan avtomatik javob beriladi.
7. 20 soniya ichida INVITE kelmasa, CallKit qo'ng'irog'i "failed" deb yopiladi.

Server tomonidagi talablar: [PUSH_SERVER.md](PUSH_SERVER.md).

## 6. Litsenziya

MicroSIP va PJSIP — **GPL v2 (yoki keyingi)**. Shu sababli bu port ham GPL v2+ (`COPYING`). Amalda:

* Dasturni tarqatsangiz (App Store, TestFlight, .dmg) — to'liq manba kodini ham ochiq qilishingiz shart.
* **App Store va GPL** — Apple'ning foydalanish shartlari GPL bilan ziddiyatli deb hisoblanadi (VLC 2011 holati). Yopiq/tijoriy tarqatish uchun Teluu'dan **PJSIP tijoriy litsenziyasi** kerak va MicroSIP kodidan nusxa olinmagan bo'lishi kerak (bu portda MicroSIP kodi so'zma-so'z ko'chirilmagan, mantiq Swift/ObjC'da qayta yozilgan, lekin hujjatlashtirilgan "derivative" sifatida GPL saqlangan).
* "MicroSIP" nomi va logotipi ishlatilmadi — ilova nomi `SIPPhone` (o'zgartirish mumkin).
