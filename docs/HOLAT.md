# Loyiha holati: nima qilingan, nima qoldi

Oxirgi yangilanish: 2026-yil 15-dekabr, versiya 1.1.0.

## 1. Bajarilgan ishlar

| Bo'lim | Holat | Qanday tekshirilgan |
|---|---|---|
| MicroSIP 3.23.5 manba kodi tahlili | ✅ | [ANALYSIS.md](ANALYSIS.md) |
| PJSIP 2.18 XCFramework (iOS qurilma, simulyator, macOS) | ✅ | `scripts/build-pjsip.sh` bilan build |
| SIP engine (Obj-C, PJSUA ustida) | ✅ | Mac'da ikki jarayon o'rtasida avtomatik sinov: qo'ng'iroq, Opus, hold/unhold, DTMF yuborish, SIP MESSAGE, X- sarlavhalar |
| Umumiy SwiftUI interfeysi (iOS + macOS) | ✅ | Simulyator va macOS build |
| Kiruvchi / chiquvchi qo'ng'iroq, javob, hold, tugatish, tarix | ✅ | Simulyatorda qo'lda sinov |
| Bir nechta SIP hisob bir vaqtda | ✅ | Soxta registrar bilan: biri 200 OK, biri 403 — holatlar to'g'ri; haqiqiy iPhone'da 2 ta FreePBX hisobi |
| Nostandart port (masalan FreePBX 14 `chan_pjsip` 5160) | ✅ | REGISTER ham, INVITE ham shu portga borishi soxta server bilan tasdiqlangan |
| iOS CallKit integratsiyasi | ✅ (qurilmada) | Simulyatorda CallKit oynasi yo'q, shuning uchun u yerda ilovaning o'z ekrani ishlatiladi |
| Bepul Apple ID: "Fonda doimiy ulanish" rejimi | ✅ | Haqiqiy iPhone'da o'rnatilgan; qo'ng'iroqdan keyin rejim qayta yoqilmaslik xatosi tuzatilgan |
| Diagnostika logi (Sozlamalar → Diagnostika) | ✅ | Haqiqiy iPhone'dan log olingan |
| PushKit (VoIP push) kodi | ✅ yozilgan, ⏳ sinalmagan | Pullik hisob kerak |
| macOS: menyu bar, ringtone, bildirishnoma, `sip:`/`tel:` havolalar | ✅ build | Mac ilovasi ishga tushgan, UI ko'rib chiqilmagan |
| Interfeys tillari: o'zbek, ingliz, rus, ispan | ✅ | Simulyatorda rus tilida ko'rilgan |
| Video qo'ng'iroq (H.264, Grandstream GXV / Yealink bilan mos) | ✅ engine, ⏳ telefonda | Mac'da ikki jarayon: video ulandi, kamera o'chir/yoq, hold/unhold, tugatish — muammosiz. iPhone'da haqiqiy kamera bilan sinash kerak |
| Engine'ni alohida navbatga (queue) ko'chirish | ✅ | Metal renderer + asosiy oqim o'rtasidagi deadlock topildi va bartaraf etildi |
| Telefon kontaktlari (iPhone/Mac Contacts) va ism aniqlash | ✅ | Simulyatorda |
| PBX ma'lumotnomasi AMI orqali (PJSIP + chan_sip, ism, holat) | ✅ | Soxta AMI server bilan; haqiqiy FreePBX'da sinash kerak |
| Mac uchun DMG (universal, GitHub Releases) | ✅ | ad-hoc imzo, notarizatsiyasiz |
| Ochiq kod: https://github.com/Bekkodag/SIPPhone (GPL v2+) | ✅ | Maxfiy ma'lumotlar tozalangan |

## 2. Pullik Apple Developer hisob olgandan keyin qilinadigan ishlar

To'liq qo'llanma: [PULLIK_HISOB.md](PULLIK_HISOB.md). Qisqacha ro'yxat:

- [ ] Apple Developer Program'ga a'zo bo'lish (99$/yil), Team ID olish
- [ ] APNs kaliti (`.p8`) yaratish, Key ID'ni yozib olish
- [ ] `Config/Local.xcconfig` da Team ID'ni almashtirish, iOS target'ga `iOS/SIPPhone-Push.entitlements`
- [ ] Ilovada VoIP push token paydo bo'lganini tekshirish
- [ ] `server/send_voip_push.py` bilan qulflangan telefonga sinov push yuborish
- [ ] **FreePBX push hook'ini yozish va sinash** (hali yozilmagan): predial hook → push → qayta REGISTER kutish → Dial. FreePBX 17 (PJSIP 5060) va FreePBX 14 (chan_pjsip 5160) ikkalasi uchun
- [ ] FreePBX extension sozlamalari: Max Contacts ≥ 3, Remove Existing = Yes, Qualify = 0
- [ ] Push ishlagach "Fonda doimiy ulanish"ni o'chirish (batareya tejaladi)
- [ ] Mac DMG'ni Developer ID bilan imzolash va notarizatsiya qilish (`docs/MAC_ORNATISH.md`, oxirgi bo'lim) — shunda Mac'da "Open Anyway" kerak bo'lmaydi
- [ ] Ixtiyoriy: TestFlight orqali boshqa foydalanuvchilarga tarqatish

## 3. Ma'lum cheklovlar

- **Bepul Apple ID:** ilova 7 kunda bir Xcode'dan qayta o'rnatiladi; ilova surib yopilsa yoki telefon qayta yonsa, ochilmaguncha qo'ng'iroq kelmaydi.
- **Telefon VPN orqali ulanganda:** VPN qulflangan ekranda uzilsa, qo'ng'iroq kelmaydi (VPN ilovasida "Always-on / Connect On Demand").
- **Video:** 1280×720 @30 kadr, 1,5 Mbit/s (Sozlamalarda o'zgartiriladi), H.264 level 3.1. Faqat H.264 (VideoToolbox). VP8/VP9 yo'q — Grandstream / Yealink / Fanvil video telefonlari H.264'ni qo'llaydi. Ilova fonga o'tganda iOS kamerani to'xtatadi (suhbatdosh rasmi qotib qoladi), ilovaga qaytganda davom etadi. Kamerasiz Mac'da (Mac mini) kamera o'rniga sinov rasmi yuborilishi mumkin.
- **DTMF qabul qilish** soxta (ovozsiz) muhitda sinalmagan; haqiqiy qo'ng'iroqda ishlashi kutiladi.
- **SIP MESSAGE:** server (FreePBX) `message_context` / `accept_outofcall_message` sozlanmagan bo'lsa ishlamaydi; oflayn xabarlar saqlanmaydi.
- **DTLS-SRTP** yo'q (PJSIP Apple TLS backend'i bilan); SDES-SRTP bor.
- **App Store:** GPL sababli App Store'ga chiqarish huquqiy jihatdan muammoli ([ANALYSIS.md §6](ANALYSIS.md)).

## 4. Keyingi bosqich uchun g'oyalar (MicroSIP'da bor, portda hali yo'q)

- Video: ekranni aylantirish (landscape), VP8 kodeki, video yozib olish
- Kontaktlar va tarixni CSV import/eksport (MicroSIP `ImportDlg` / `ExportDlg`)
- Tez terish tugmalari (MicroSIP `Shortcuts`, BLF bilan)
- USB garnitura tugmalari (MicroSIP `Hid.cpp`) — macOS uchun
- Users directory (XML/JSON telefon kitobi URL'dan)
- Ilova ichida til tanlash (hozir tizim tilidan olinadi)

## 5. Tillar

Interfeys matnlari `Shared/Localizable.xcstrings` (String Catalog) da: asosiy til o'zbek, tarjimalar ingliz, rus, ispan. Ruxsat matnlari: `iOS/InfoPlist.xcstrings`, `macOS/InfoPlist.xcstrings`.

* **Tilni almashtirish:** iPhone'da **Sozlamalar → SIP-phone → Til**; Mac'da **System Settings → General → Language & Region → Applications → SIP-phone**. Ro'yxatda bo'lmagan tilda telefon bo'lsa, ilova inglizcha ochiladi.
* **Yangi til qo'shish:** Xcode'da `Localizable.xcstrings` ni oching → pastdagi **+** → tilni tanlang → tarjimalarni yozing; `project.yml` dagi `CFBundleLocalizations` ga til kodini qo'shing.
