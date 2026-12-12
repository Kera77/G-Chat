# Google Chat (natív macOS wrapper)

Könnyű, külső függőség nélküli macOS app (Swift + AppKit + WKWebView), ami a https://chat.google.com oldalt futtatja önálló Dock-alkalmazásként, Chrome nélkül.

## Követelmények
- macOS 14+
- Xcode (parancssori eszközökkel)
- XcodeGen: `brew install xcodegen`

## Letöltés
A legfrissebb verzió a [Releases](https://github.com/Kera77/G-Chat/releases/latest) oldalon, vagy a Wingmate-ben: *Settings › Chats › Google Chat › Download*.

Új kiadás: `./scripts/release.sh <verzió>` (verzió, commit, tag, push); a GitHub Actions buildel, a „Dynotch Self-Signed” tanúsítvánnyal aláír (e-mail-cím nélkül), és létrehozza a release-t. Kell hozzá a `SIGNING_CERT_P12` és `SIGNING_CERT_PASSWORD` secret.

## Build és telepítés
```bash
./build.sh
```
A szkript: `xcodegen generate` → Release build `xcodebuild`-dal (ad-hoc aláírás, App Sandbox) → a `Google Chat.app` bemásolása a `/Applications` mappába (a futó példányt előtte bezárja).

Kézzel:
```bash
xcodegen generate
xcodebuild -project GoogleChat.xcodeproj -scheme GoogleChat -configuration Release -derivedDataPath build build
ditto "build/Build/Products/Release/Google Chat.app" "/Applications/Google Chat.app"
```

Ikon újragenerálása (opcionális): `swift scripts/make-icon.swift`
Link-szabályok öntesztje: `swiftc Sources/Links.swift Tests/main.swift -o /tmp/links_check && /tmp/links_check`

## Felépítés
| Fájl | Tartalom |
|---|---|
| `project.yml` | XcodeGen projekt, Info.plist és entitlementek |
| `Sources/main.swift` | AppDelegate, menü, értesítés-kattintás, automatikus újratöltés (`backgroundReloadInterval` = 1 óra) |
| `Sources/ChatController.swift` | WKWebView: User-Agent, felugró ablakok, linkek, letöltés, fájlfeltöltés, kamera/mikrofon, Dock-badge, értesítés-shim |
| `Sources/Reader.swift` | A Wingmate láthatatlan olvasó ablaka („Wingmate Reader”): ugyanaz a bejelentkezés, nincs hang, értesítést csak a főablak alvása alatt küld, az olvasottnak jelölést csak a Wingmate engedélyére küldi el; képeket nem tölt be, és memória miatt óránként új webfolyamatban indul |
| `Sources/Settings.swift` | Beállítások ablak (Cmd+,): a küldéskori ugrás javításának kapcsolója |
| `Sources/Links.swift` | Mely domainek maradnak az appban (Google + SSO), Google link-átirányító kezelése |

## Működés röviden
- **Bejelentkezés** a perzisztens alapértelmezett adattárban (a sandbox-konténerben) marad meg.
- **User-Agent:** a WebKit alap UA-ja + `Version/<Safari verzió> Safari/605.1.15`, vagyis pontosan olyan, mint a Safarié.
- **Linkek:** a google.com, gstatic.com és googleusercontent.com, valamint az SSO-domainek (Microsoft, Okta, OneLogin, Duo, Ping, Auth0, JumpCloud) az appban maradnak; a popupok külön ablakban nyílnak. Minden más kattintott link, és minden, ami a Google link-átirányítóján (`google.com/url?q=`) megy át, az alapértelmezett böngészőben nyílik meg. A főablakban az automatikus átirányítások bármilyen domainre engedélyezettek, így a saját domainű céges ADFS is működik.
- **Értesítések:** egy JS-shim lecseréli a `window.Notification`-t (és a `showNotification`-t), ami natív értesítést küld. Kattintásra előjön az ablak, és lefut az oldal saját `onclick`-je, ami a beszélgetésre ugrik.
- **Ablak bezárása** csak elrejti az appot; a Dock-ikonra kattintva visszajön. A Cmd+Q kilép.
- **Memória:** Cmd+R új webfolyamatban tölti újra az oldalt (a sima újratöltés nem adná vissza a memóriát). Ugyanez magától is megtörténik 1 óra háttérben töltött idő után, alvásból ébredéskor és 2 GB fölött, de csak akkor, ha az ablak egyik monitor látható Space-én sincs ott, és nincs hívás, felugró ablak vagy elküldetlen szöveg. Kis méretre váltva (Cmd+M, sárga gomb), ha közben másik appban dolgozol, 1–2 percen belül a főablak webfolyamata leáll; az értesítéseket és a Dock-számot addig az olvasó ablak küldi. Az ablak visszahozásakor vagy az app aktiválásakor ugyanaz az oldal töltődik vissza. Hívás, felugró ablak vagy elküldetlen szöveg mellett nem áll le. Ha a WebContent-folyamat összeomlik, az oldal is újratöltődik.

## Megjegyzések
- Az olvasatlan-szám a Chat `navigator.setAppBadge()` hívásából jön, mert a Chat nem írja be az ablak címébe. Ha a macOS nem engedélyezi az app értesítéseit, a Dock nem mutatja a rendszerjelvényt; ilyenkor az app maga rajzolja a számot az ikonra (`Sources/DockBadge.swift`).
- Ad-hoc aláírás: egy újrabuild után a macOS újra kérheti a kamera-, mikrofon- és értesítési engedélyt.
- A sütik itt vannak: `~/Library/Containers/local.gchat.GoogleChat/`. Ha ezt a mappát törlöd, kijelentkezel.
