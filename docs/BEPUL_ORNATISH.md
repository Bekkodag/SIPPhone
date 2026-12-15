# SIP-phone'ni o'z telefoningizga BEPUL o'rnatish

Bu qo'llanma dasturchi bo'lmagan odam uchun yozilgan. Apple'ga 99$ to'lash **shart emas**. Kerak bo'ladigan narsalar:

* shu Mac (Xcode o'rnatilgan),
* iPhone va USB kabel,
* oddiy **Apple ID** (iPhone'da ishlatadiganingiz bo'lsa ham bo'ladi).

---

## Avval bilib qo'ying: bepul va pullik hisob farqi

| | Bepul Apple ID | Pullik (99$/yil) |
|---|---|---|
| O'z iPhone'ingizga o'rnatish | ✅ | ✅ |
| Ilova qancha ishlaydi | **7 kun**, keyin Xcode'dan qayta o'rnatish kerak (1 daqiqa) | 1 yil |
| Telefon qulflanganda qo'ng'iroq keladi | ✅ "Fonda doimiy ulanish" rejimi orqali | ✅ push orqali (tejamkorroq) |
| Ilovani surib yopib qo'ysangiz ham qo'ng'iroq keladi | ❌ | ✅ |
| Server tomonida push sozlash | kerak emas | kerak |
| Batareya | biroz ko'proq sarflanadi | normal |
| Mac'dagi ilova | ✅ cheklovsiz | ✅ |

**Nega shunday?** Telefon qulflanganda iOS ilovalarni "uxlatadi". Pullik hisobda server Apple orqali telefonni "uyg'otadi" (VoIP push). Bepul hisobda Apple push'ga ruxsat bermaydi. Shuning uchun SIP-phone'da maxsus **"Fonda doimiy ulanish"** rejimi qildim: ilova orqa fonda eshitilmaydigan "jim ovoz" ijro etib turadi. Shunda iOS uni uxlatmaydi, SIP serverga ulanish uzilmaydi. Qo'ng'iroq kelganda telefon odatdagi qo'ng'iroq kabi to'liq ekranda jiringlaydi, qulflangan ekranda ham. Bu rejim sukut bo'yicha yoqilgan.

**Muhim qoida:** ilovani ochib, keyin shunchaki ekrandan chiqib keting (Home). Uni ilovalar ro'yxatida **yuqoriga surib yopmang**, aks holda qo'ng'iroqlar kelmaydi. Telefon qayta yoqilgandan keyin ham SIP-phone'ni bir marta oching.

---

## 1-qadam. Xcode'ga Apple ID qo'shish (bir marta)

1. **Xcode**'ni oching.
2. Yuqori menyudan: **Xcode → Settings…** (yoki `⌘ ,`).
3. **Accounts** bo'limi → pastdagi **+** tugmasi → **Apple Account** → Apple ID va parolingizni kiriting.
4. Ro'yxatda ismingiz va **"(Personal Team)"** yozuvi paydo bo'ladi. Bu sizning bepul "Team"ingiz, alohida Team ID olish shart emas.

## 2-qadam. iPhone'ni tayyorlash (bir marta)

1. iPhone'ni kabel bilan Mac'ga ulang. iPhone'da **"Bu kompyuterga ishonasizmi?" → Ishonish** ni bosing, parolni kiriting.
2. iPhone'da **Developer Mode**'ni yoqing:
   **Sozlamalar → Maxfiylik va xavfsizlik (Privacy & Security) → Developer Mode → yoqish** → telefon qayta yonadi → **Turn On** ni tasdiqlang.
   (Agar bu band ko'rinmasa, avval 3-qadamni qiling. Xcode telefonni bir marta ko'rgandan keyin u paydo bo'ladi.)

## 3-qadam. Loyihani ochish va imzolash

1. Finder'da `microsip-porting/SIPPhone/SIPPhone.xcodeproj` faylini ikki marta bosing.
2. Chap tomondagi ro'yxatda eng yuqoridagi ko'k **SIP-phone** belgisini bosing.
3. O'rtada **TARGETS** ro'yxatidan **SIPPhone-iOS** ni tanlang → yuqoridagi **Signing & Capabilities** yorlig'i.
4. **Automatically manage signing** belgilangan bo'lsin.
5. **Team** ro'yxatidan **"Ismingiz (Personal Team)"** ni tanlang.
6. **Bundle Identifier** — ilovaning noyob nomi. Uni `Config/Local.xcconfig` faylida o'zgartirish qulayroq: `Config/Local.xcconfig.example` dan nusxa oling va `DEVELOPMENT_TEAM` hamda `BUNDLE_ID_PREFIX` (masalan `com.ismingiz.sipphone`) ni yozing. Qizil xato chiqib "not available" desa, prefiksni boshqasiga o'zgartiring.
7. Pastda qizil xato qolmagan bo'lsa, tayyor.

> 💡 Team va Bundle ID'ni `Config/Local.xcconfig` ga yozsangiz, `xcodegen generate` ham ularni o'chirmaydi.

## 4-qadam. iPhone'ga o'rnatish

1. Xcode oynasining eng yuqorisida, o'rtada: chap tomondagi ro'yxatdan **SIPPhone-iOS** ni, o'ng tomondagisidan **iPhone'ingiz nomini** tanlang.
2. **▶ (Run)** tugmasini bosing (yoki `⌘ R`). Birinchi marta 1–3 daqiqa build bo'ladi.
3. Birinchi marta iPhone'da **"Untrusted Developer"** degan xabar chiqadi. Buni hal qilish:
   **Sozlamalar → Umumiy (General) → VPN va qurilmalarni boshqarish (VPN & Device Management)** → Apple ID'ingizni bosing → **Trust / Ishonish**.
4. Xcode'da yana **▶** bosing, ilova ochiladi.
5. Ilova mikrofon va bildirishnomalarga ruxsat so'raydi → ikkalasiga ham **Allow / Ruxsat** bering.

## 5-qadam. SIP hisobingizni kiritish

Ilovada: **Sozlamalar → SIP hisoblar → Hisob qo'shish**. Bir nechta hisob qo'shsangiz, hammasi bir vaqtda ulanadi; ⭐ belgili hisob chiquvchi qo'ng'iroqlar uchun asosiy bo'ladi, terish ekranidagi tugma orqali boshqasini tanlash mumkin.

| Maydon | Nima yoziladi |
|---|---|
| SIP server | provayder/PBX manzili, masalan `sip.example.uz` yoki `192.168.1.10` |
| Foydalanuvchi | ichki raqam / login, masalan `101` |
| Parol | SIP parol |
| Domen | odatda bo'sh qoldiriladi (server bilan bir xil) |
| Transport | odatda **UDP**. Provayder aytsa TCP yoki TLS |

**"Saqlash va ulanish"** ni bosing. Yuqoridagi nuqta **yashil** bo'lsa, ulandingiz.

Keyin **Sozlamalar → Qo'ng'iroqlarni boshqarish** ga kirib, **"Fonda doimiy ulanish"** yoqilganini tekshiring.

## 6-qadam. Tekshirish

1. Ilovani oching, ulanganini (yashil nuqta) ko'ring.
2. Home tugmasi / pastdan yuqoriga surish bilan ilovadan chiqing, so'ng telefonni qulflang.
3. Boshqa telefondan raqamingizga qo'ng'iroq qiling. Telefon odatdagi qo'ng'iroq kabi jiringlashi kerak.

## Har 7 kunda (bepul hisob cheklovi)

7 kundan keyin ilova ochilmay qoladi ("ilova endi mavjud emas"). Ma'lumotlaringiz (hisob, tarix, kontaktlar) **o'chmaydi**. Yangilash uchun:

1. iPhone'ni Mac'ga ulang (yoki bir xil Wi-Fi'da bo'lsa, ulamasa ham bo'ladi).
2. Xcode'da `SIPPhone.xcodeproj` ni oching → **▶ Run**.

Shu bilan yana 7 kun ishlaydi.

> Wi-Fi orqali o'rnatish: iPhone kabel bilan ulangan paytda Xcode'da **Window → Devices and Simulators** → iPhone'ni tanlang → **Connect via network** ni belgilang. Keyin kabel kerak emas.

## Mac uchun (cheklovsiz)

Mac versiyasi 7 kunlik cheklovsiz ishlaydi, Apple ID ham shart emas. Terminalda bitta buyruq:

```bash
cd ~/Claude-Projects/microsip-porting/SIPPhone && ./scripts/install-mac.sh
```

Ilova `Programs (Applications)` papkasiga o'rnatiladi va ochiladi. Birinchi marta mikrofon va lokal tarmoqqa ruxsat so'raydi, **Allow** bosing. Ilova yuqoridagi menyu bar'da 📞 belgisi bilan doim ishlab turadi.

---

## Muammolar va yechimlar

| Muammo | Yechim |
|---|---|
| Xcode: "Failed to register bundle identifier" / "not available" | 3-qadam, 6-band: Bundle Identifier'ni boshqasiga o'zgartiring |
| Xcode: "Developer Mode disabled" | 2-qadam, 2-band |
| iPhone: "Untrusted Developer" | 4-qadam, 3-band |
| Xcode: "Your maximum App ID limit has been reached" | Bepul hisobda haftasiga 10 ta App ID, bir vaqtda 3 ta ilova. Bundle ID'ni tez-tez o'zgartirmang, eskisini ishlating |
| Nuqta qizil, "Xato 401/403" | Login yoki parol noto'g'ri |
| Nuqta qizil, "Xato 408" | Server manzili noto'g'ri yoki internet yo'q. Transport'ni TCP'ga o'zgartirib ko'ring |
| Qulflangan ekranda qo'ng'iroq kelmadi | "Fonda doimiy ulanish" yoqilganini tekshiring. Ilovani surib yopmang. Telefon qayta yonganidan keyin ilovani bir marta oching. **Low Power Mode** (quvvat tejash) yoqilgan bo'lsa, iOS fondagi ilovalarni tezroq to'xtatadi |
| Qaysi paytda uzilganini bilish | Ilovada **Sozlamalar → Diagnostika**: log faylini ulashing (Telegram / AirDrop). "heartbeat" yozuvlari to'xtagan vaqt — ilova uxlatilgan vaqt |
| Telefon qulflanganda VPN uziladi | Server ichki manzilda (VPN orqali) bo'lsa, VPN ilovasida "Connect On Demand" / "Always-on" ni yoqing, aks holda telefon qulflanganda server bilan aloqa uziladi |
| Suhbatda ovoz bir tomonga eshitilmayapti | Sozlamalar → Tarmoq → STUN'ni yoqing (`stun.l.google.com:19302`) yoki SIP hisobda "IP qayta yozish (NAT)" yoqilganini tekshiring |

## Keyinchalik pullik hisob olsangiz

To'liq qo'llanma: [PULLIK_HISOB.md](PULLIK_HISOB.md). Qisqacha:

1. Xcode'da Team'ni pullik hisobingizga almashtiring.
2. **Signing & Capabilities → + Capability → Push Notifications** qo'shing (yoki `CODE_SIGN_ENTITLEMENTS` ni `iOS/SIPPhone-Push.entitlements` ga o'zgartiring).
3. Serverni [PUSH_SERVER.md](PUSH_SERVER.md) bo'yicha sozlang.

Shunda "Fonda doimiy ulanish"ni o'chirib qo'yish mumkin: batareya tejaladi va ilova yopiq bo'lsa ham qo'ng'iroq keladi.

## Video qo'ng'iroq

* **Terish** ekranida yashil tugmaning chap tomonidagi 🎥 tugma — video qo'ng'iroq. Qo'ng'iroqlar tarixi va kontaktlarda: bosib turing → **Video qo'ng'iroq**.
* Kiruvchi video qo'ng'iroqda uchta tugma chiqadi: **Rad etish**, **Kamerasiz** (suhbatdoshni ko'rasiz, u sizni ko'rmaydi), **Video bilan**.
* Suhbat paytida: **Karnay** — ovozni karnayga o'tkazish (video qo'ng'iroqda avtomatik yoqiladi), **Kamera** — kamerangizni yoqish/o'chirish (oddiy qo'ng'iroqqa video qo'shish ham shu tugma), **Almashtirish** — old/orqa kamera.
* **Kamerani oldindan tekshirish:** Sozlamalar → Audio va kodeklar → Video → **Kamerani tekshirish** — o'zingizni ko'rasiz, old/orqa kamerani almashtirish mumkin. Video qo'ng'iroq ulanguncha ham ekranda o'z ko'rinishingiz turadi.
* Birinchi video qo'ng'iroqda iPhone kameraga ruxsat so'raydi — **Allow**.
* Sozlamalar → Audio va kodeklar → **Video**: video qo'ng'iroqlarni o'chirish, avtomatik kamera bilan javob berish, HD (1280×720) va video sifati (bitreyt, sukut bo'yicha 1536 kbit/s). Internet sekin bo'lsa, bitreytni 768 ga tushiring.
* Grandstream telefonda video kodek ro'yxatida **H.264** yoqilgan bo'lishi kerak (odatda sukut bo'yicha yoqilgan).

## Kontaktlar: telefon va PBX

* **Telefon kontaktlari:** ilova iPhone kontaktlaringizni (ruxsat bilan, faqat o'qish uchun) ko'rsatadi va kiruvchi qo'ng'iroqda ismni shundan oladi. O'chirish: Sozlamalar → Qo'ng'iroqlarni boshqarish → "Telefon kontaktlarini ko'rsatish".
* **PBX ma'lumotnomasi (AMI):** FreePBX'dagi barcha extension'lar (raqam, ism, holat) Kontaktlarda "PBX · <hisob>" bo'limida chiqadi.
  1. FreePBX: **Settings → Asterisk Manager Users → Add Manager**. Manager name va Manager secret yozing; **Deny** `0.0.0.0/0.0.0.0`, **Permit** — faqat sizning tarmog'ingiz (masalan VPN tarmog'i); **Read** va **Write** ro'yxatida faqat `system` va `reporting` belgilang → Submit → Apply Config.
  2. Ilova: **Sozlamalar → SIP hisoblar → hisob → "PBX'dan raqamlarni olish (AMI)"** → login va parol → **Tekshirish**. Host bo'sh qolsa, SIP server manzili ishlatiladi, port 5038.
  3. Ro'yxat ilova ochilganda (10 daqiqada bir) va Kontaktlarni pastga tortganda yangilanadi. PBX raqamiga qo'ng'iroq o'sha PBX hisobidan ketadi.
