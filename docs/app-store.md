# App Store Connect

Podklady pro záznam appky a TestFlight (ios #13). Texty jsou návrh, před odesláním je schválí Jan.

## Záznam appky

| Pole | Hodnota |
|---|---|
| Bundle ID | `cz.janprasil.screenshotnote.ios` (widget `cz.janprasil.screenshotnote.ios.widgets`) |
| App Group | `group.cz.janprasil.screenshotnote` |
| Tým | `9NWSHFDN9T` |
| SKU | `screenshotnote-ios` |
| Primární jazyk | čeština; lokalizace angličtina |
| Kategorie | Developer Tools, vedlejší Productivity |
| Cena | zdarma, bez nákupů v appce |
| Věková kategorie | 4+ (žádný z dotazníku neplatí) |
| Copyright | 2026 Jan Prášil |
| Podpora | https://screenshotnote.com/help |
| Marketing | https://screenshotnote.com |
| Zásady ochrany osobních údajů | https://screenshotnote.com/legal/apps_privacy (iPhone je článek 3, účinný od v4 z 15. 12. 2026) |

## Texty (cs)

- **Název:** Screenshot Note
- **Podtitul (30):** Screenshoty z iPhonu do Macu
- **Propagační text (170):** Nahrávej testování svojí appky a na konci pošli screenshoty i záznamy obrazovky do jedné relace na Macu. Bez účtu, bez cloudu v telefonu.
- **Klíčová slova (100):** snímek obrazovky,záznam obrazovky,testování,QA,bug report,Mac,relace,anotace,spoušť,vývojář
- **Popis:**

  Screenshot Note pro iPhone je společník aplikace Screenshot Note na Macu.

  NAHRÁVÁNÍ DO RELACE
  Zapni nahrávání a testuj svou appku. Screenshoty a záznamy obrazovky děláš jako obvykle. Na konci appka najde ve Fotkách všechno z doby nahrávání, ty odškrtneš, co do relace nepatří, a zbytek pošle do Macu. Zapomněl jsi nahrávání zapnout? Otoč minutku zpátky až o hodinu.

  SPOUŠŤ PRO MAC
  Vyber displej Macu a zmáčkni spoušť na telefonu. Snímek pořídí Mac a připraví ho do relace ke kontrole. Umí i časovač.

  NA ZAMČENÉ OBRAZOVCE
  Běžící nahrávání vidíš v Live Activity a Dynamic Islandu, ukončíš ho jedním klepnutím. Po dvou hodinách ti appka připomene, že nahrávání pořád běží.

  SOUKROMÍ
  iPhone mluví jen s tvým spárovaným Macem, napřímo přes místní síť nebo Wi‑Fi mezi zařízeními, šifrovaně. Bez účtu a bez analytiky. Na Macu všechno čeká na tvou kontrolu, do cloudu nic nejde samo.

  Potřebuješ Screenshot Note pro Mac, je zdarma: screenshotnote.com/download

## Texty (en)

- **Name:** Screenshot Note
- **Subtitle (30):** iPhone screenshots to your Mac
- **Promotional text (170):** Record your app testing and send the screenshots and screen recordings into one session on your Mac. No account, no cloud on the phone.
- **Keywords (100):** capture,screen recording,testing,QA,bug report,Mac,session,annotate,shutter,developer
- **Description:**

  Screenshot Note for iPhone is the companion to Screenshot Note on the Mac.

  RECORD INTO A SESSION
  Start recording and test your app. Take screenshots and screen recordings as usual. When you stop, the app finds everything from that time in Photos, you uncheck what doesn't belong, and the rest goes to your Mac. Forgot to start recording? Turn the dial back up to an hour.

  SHUTTER FOR YOUR MAC
  Pick a Mac display and press the shutter on your phone. The Mac takes the shot and queues it for the session, ready for your review. A timer is available too.

  ON THE LOCK SCREEN
  See the running recording in a Live Activity and the Dynamic Island, and stop it with one tap. After two hours the app reminds you that recording is still on.

  PRIVACY
  Your iPhone talks only to your paired Mac, directly over the local network or device-to-device Wi‑Fi, encrypted. No account and no analytics. On the Mac everything waits for your review; nothing goes to the cloud on its own.

  You need Screenshot Note for Mac, it's free: screenshotnote.com/download

## Screenshoty

`scripts/app-store-screenshots.sh` pořídí 5 obrazovek ukázky česky i anglicky na iPhonu 17 Pro Max (6,9″, 1320 × 2868) do `build/app-store-screenshots/{cs,en}`:
domů, spoušť, výběr relace, minutka, nastavení. Ukázka běží s `-SNDemo`, konkrétní obrazovku otevře `-SNScreen remote|record|settings`, minutku `-SNPreviewStart`.

## Poznámky pro App Review (en)

> Screenshot Note for iPhone is a companion to the free Screenshot Note app for macOS (https://screenshotnote.com/download). It works only with a Mac paired over the local network, so the review device needs no account.
>
> To review without a Mac: open the app, tap "Continue", then "Allow and search" (iOS asks for Local Network access, and the pairing screen may ask for the Camera; either answer works), and on the "Pair with a Mac" screen tap "Try the demo without a Mac". The demo shows a sample Mac with two displays and sample sessions; you can try the shutter, recording into a session with the rewind dial, and Settings. Nothing is sent in demo mode. A paired user can also start the demo from Settings › About › "Try the demo".
>
> Permissions: Photos (full access) to find screenshots and screen recordings taken during a recording window (optionally turned back up to an hour with the rewind dial); the captures are new, so they cannot be preselected with the picker or limited access. The user reviews the matches and sends only the selected ones; only screenshots and screen recordings from that window are shown or sent. Without Photos access the remote Mac shutter still works; starting a recording without full access shows a sheet that explains why and opens iOS Settings. Local Network and Bonjour (_snlink._tcp) to find and connect to the paired Mac; Camera only to scan the pairing QR code (an invite link works without it); Notifications for an optional local reminder after two hours of recording.
>
> Privacy: the policy is linked in App Store Connect and in the app under Settings › About › "Privacy Policy" (also in demo mode). The policy covers all three Screenshot Note apps (Mac, iPhone, Chrome extension) and therefore also mentions the optional cloud service of Performance4 s.r.o. The iPhone app itself never contacts a server: it has no backend, login, analytics, ads or crash reporting and talks only to the user's own paired Mac. Any cloud upload happens later in the separate Mac app, only if the user connects a cloud account there. Hence "Data Not Collected".
>
> Demo video of real pairing and transfer: [ODKAZ NA VIDEO, doplnit před odesláním]

## Šifrování (export compliance)

`ITSAppUsesNonExemptEncryption = NO` je v `App/Info.plist`. Appka používá jen šifrování systému (TLS v Network.framework, CryptoKit pro odvození klíče při párování) pro spojení s vlastním Macem uživatele, což spadá pod výjimku pro standardní šifrování. Dokumentace k exportu se nenahrává.

## App Privacy

**Data Not Collected.** Appka vývojáři ani třetím stranám nic neposílá, nemá server, analytiku, reklamu ani hlášení pádů (`PrivacyInfo.xcprivacy`: tracking false, žádná sbíraná data). Data jdou jen mezi zařízeními uživatele (iPhone → jeho Mac), to se za sběr nepočítá.

## TestFlight

1. V App Store Connect založit appku s údaji výše (Jan, účet vývojáře).
2. V Xcode: Product › Archive (schéma ScreenshotNote, cíl Any iOS Device), Distribute App › App Store Connect › Upload. Podpis automaticky týmem `9NWSHFDN9T`, App Group musí být v profilu appky i widgetu.
3. Interní testování: přidat Jana jako interního testera, build je k dispozici po zpracování (obvykle do 30 min).
4. Externí testování (volitelné) vyžaduje beta review: použít poznámky pro review výše a kontaktní údaje.
5. Před vydáním: zvýšit `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` v `project.yml`, zásady pro iPhone schválené a publikované.
