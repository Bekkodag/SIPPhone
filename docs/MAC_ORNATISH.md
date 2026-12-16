# SIP-phone'ni Mac'ga o'rnatish (DMG)

Xcode kerak emas. macOS 13 Ventura va undan yangi; Apple Silicon (M1–M4) va Intel Mac'larda ishlaydi.

## O'rnatish

1. [Releases](https://github.com/Bekkodag/SIPPhone/releases/latest) sahifasidan `SIP-phone-<versiya>.dmg` faylini yuklab oling.
2. Faylni ikki marta bosing — oyna ochiladi.
3. **SIP-phone** ikonkasini yonidagi **Applications** papkasiga sudrab tashlang.
4. DMG oynasini yoping (Finder'da "Eject" bosing).

## Birinchi ishga tushirish

Ilova hali Apple tomonidan **notarizatsiya qilinmagan** (buning uchun pullik Apple Developer hisobi kerak, pastga qarang). Shuning uchun birinchi marta macOS ogohlantiradi:

1. **Applications → SIP-phone** ni oching. *"SIP-phone" cannot be opened / Apple could not verify…* degan oyna chiqadi → **Done** (yoki **Cancel**) bosing.
2. **System Settings → Privacy & Security** ga kiring, pastga tushing.
3. *"SIP-phone" was blocked…* yozuvi yonidagi **Open Anyway** tugmasini bosing, Mac parolingizni kiriting.
4. Ilovani yana oching → **Open**.

Bu faqat bir marta qilinadi. Keyin ilova odatdagidek ochiladi.

> Terminal bilan muqobil yo'l (ehtiyotkor foydalanuvchilar uchun): `xattr -dr com.apple.quarantine /Applications/SIP-phone.app`

Keyin mikrofon, kamera va bildirishnomalar uchun so'rovlar chiqadi — **Allow**.

## Sozlash

**Sozlamalar → SIP hisoblar → Hisob qo'shish.** Ilova menyu bar'da (yuqorida 📞) doim ishlab turadi, oynani yopsangiz ham qo'ng'iroq qabul qiladi. Butunlay chiqish: menyu bar 📞 → **Chiqish**.

Bitta raqam bir vaqtda iPhone va Mac'da ishlatilsa, FreePBX'da extension'ning **Max Contacts** qiymati 2 yoki undan ko'p bo'lishi kerak.

## Yangilash

Yangi DMG'ni yuklab oling va xuddi shunday Applications'ga sudrang (**Replace**). Hisoblar va tarix saqlanib qoladi.

## O'chirish

Applications'dagi SIP-phone'ni Trash'ga tashlang. Ma'lumotlarni ham o'chirish uchun: `~/Library/Application Support/SIPPhone` va `~/Documents/Logs/sipphone-*.log`.

## Ishlab chiquvchi uchun: DMG yasash

```bash
./scripts/make-dmg.sh
```
Natija: `dist/SIP-phone-<versiya>.dmg` (universal: arm64 + x86_64).

**Pullik Apple Developer hisobi bilan** ogohlantirishsiz ochiladigan (notarizatsiyadan o'tgan) DMG:
1. Xcode → Settings → Accounts → Manage Certificates → **+ → Developer ID Application**.
2. App-specific parol bilan notarytool profilini saqlang:
   `xcrun notarytool store-credentials sipphone --apple-id <email> --team-id <TEAMID> --password <app-specific-parol>`
3. `SIGN_ID="Developer ID Application: Ismingiz (TEAMID)" NOTARY_PROFILE=sipphone ./scripts/make-dmg.sh`
