# Scheda Hardware, Stack Software & Gotchas Tecnici — Tolino Shine 2 HD

Documento di riferimento verificato direttamente sul dispositivo reale via ADB e sui sorgenti estratti da `koreader-android-arm-v2023.10.apk`.

---

## 1. Hardware & Sistema Operativo

| Parametro | Valore verificato |
| :--- | :--- |
| **Modello** | Tolino Shine 2 HD (`product: ntx_6sl`, `model: tolino`) |
| **CPU / ABI** | Freescale i.MX6 SoloLite — **ARMv7 32-bit (`armeabi-v7a`)** *(no `arm64`)* |
| **Display** | 6" E-Ink Carta, **300 PPI**, framebuffer **`1072 × 1448 px`** verticale (`480×800` scala `1.81×` → `868×1448` centrato) |
| **Luce frontale** | Sì, monocromatica (controllabile via `Device:getPowerDevice()`), senza regolazione temperatura/warmth |
| **Sensori / Tasti** | Touch capacitivo; **tasto fisico centrale** (`KEYCODE_BACK` `[4]` dentro KOReader); tasto Accensione in alto. **Nessun IMU/accelerometro**, **nessun tasto fisico laterale**. |
| **OS / Firmware** | Firmware Tolino **`16.2.0`** su **Android 4.4.2 KitKat (API 19)** — **NO root** |
| **Storage interno** | ~2,0 GB liberi (`/sdcard` → `/storage/sdcard1` → `/mnt/media_rw/sdcard1`) |
| **Debug Menu Tolino** | Digitare `112358132fb` nella barra di ricerca dell'app Tolino nativa (`de.telekom.epub`) |
| **Strumenti sul PC** | ADB in `%USERPROFILE%\Downloads\Tolino_Setup\platform-tools\adb.exe`; backup setup locale in `%USERPROFILE%\Downloads\Tolino_Setup\` |

---

## 2. Stack Software Installato

1. **KOReader `v2023.10`** (`org.koreader.launcher`, `koreader-android-arm-v2023.10.apk`):
   - **Motore:** LuaJIT 2.1 + LuaSec 1.3.1 + **OpenSSL 1.1.1 bundlato** (TLS 1.2 / 1.3 + SNI nativi, indipendenti dallo stack SSL vecchio di Android 4.4).
   - **Vincolo versione:** **non aggiornare** a build 2024–2026: su Android 4.4.2 `ntx_6sl` crashano all'avvio per `SecurityException` di `androidx.core.content.FileProvider` su `/mnt/media_rw/sdcard1`.
2. **`StickyHomeBridge.apk` v1.3** (`com.sticky.homebridge`, 12 KB):
   - Dichiara `CATEGORY_HOME`, impostato come Home Android predefinita (*"Sempre"*).
   - `minSdkVersion=15`, `targetSdkVersion=19`, firmato v1+v2, **zero permessi di rete (`INTERNET` assente)**.
   - Scrive `/sdcard/koreader/settings/.stickyhome_trigger`, attende **`400 ms`** sicuri (evita race condition su `Exit`) e lancia `org.koreader.launcher`.
3. **KISS Launcher `v3.16.1`** (`fr.neamar.kiss`, 837 KB, F-Droid Archive): tenuto solo come fallback di emergenza.
4. **Plugin installati sul Tolino (`/sdcard/koreader/plugins/`):**
   - `stickyhome.koplugin` — Guscio Home 20/60/20, sotto-menu, Centro di Controllo, aggancio tasto centrale e swipe Back.
   - `sudoku.koplugin` — Gioco Sudoku "Carta e Penna Pura" + sync Cloudflare Worker.
   - `crosspoint.koplugin` (patchato con `sorting_hint = "tools"`) + `Progress sync` (KOSync nativo verso `https://sync.crosspointreader.com`).
     - *Nota:* `crosspoint.koplugin` su `v2023.10` ha un conflitto `turbo`/`sockaddr` sul solo upload statistiche; la sincronizzazione posizione di lettura passa invece da `Progress sync` e funziona al 100%.

---

## 3. Gotchas Tecnici Verificati (OBBLIGATORI per ogni nuovo plugin `.koplugin`)

1. **Encoding file Lua:** sempre **UTF-8 senza BOM** (PowerShell `Set-Content -Encoding UTF8` aggiunge BOM che fa fallire LuaJIT!).
2. **Menu plugin su KOReader `v2023.10`:** aggiungere sempre `sorting_hint = "tools"` in `menu_items.<id>`, altrimenti la voce resta nascosta.
3. **Font & DPI (evitare doppio scaling):**
   - `Font:getFace(name, size)` applica già `Screen:scaleBySize()` internamente.
   - `Screen:unscaleBySize()` **NON esiste** in `v2023.10`! Calcolare sempre `dpi_scale = Screen:scaleBySize(100) / 100` e passare `math.floor(target_px / dpi_scale + 0.5)`.
   - **MAI fare aritmetica su `face.ftsize`** (è un puntatore C FreeType `cdata`, causa crash immediato LuaJIT!). Usare un wrapper `{ face = face, px = target_px }` e calcolare la baseline con `px * 0.36`.
   - I nomi alias `cfont`/`ffont`/`tfont` sono tutti `Noto Sans`. Per font distinti usare i percorsi reali:
     - `noto/NotoSans-Regular.ttf`
     - `noto/NotoSans-Bold.ttf`
     - `noto/NotoSerif-Regular.ttf`
     - `noto/NotoSerif-Bold.ttf`
4. **Networking HTTPS verso Cloudflare / API esterne:**
   - Usare **`ssl.https` + `ltn12` + `socketutil:set_timeout(10, 20)`**.
   - **MAI usare `turbo`** (`common/turbo/cdef.lua:94: attempt to redefine 'sockaddr'` su `v2023.10`).
   - Passare **tutte le chiavi `headers` in lowercase** (`["content-length"] = #body`, `["content-type"] = "application/json"`, `["authorization"] = "Bearer ..."`, `["connection"] = "close"`): in `common/socket/http.lua` riga 155, `if headers["content-length"]` è case-sensitive e altrimenti manda `http-chunked`.
   - `req.protocol = "any"`, `req.options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1" }`, `req.verify = "none"` (LuaSec imposta `self.sock:sni(host)` automaticamente).
5. **Tasto fisico centrale & Lifecycle KOReader:**
   - Dentro KOReader il tasto centrale invia **`KEYCODE_BACK` (`[4] = "Back"`)**.
   - **MAI sovrascrivere `FileManager.onClose` o `ReaderUI.onClose`** (sono distruttori interni di `UIManager:close()`!).
   - Per intercettare il tasto centrale: usare `self.ui.back.onBack` in `ReaderUI`, `self.ui.file_chooser.onBack` in `FileManager`, e `key_events = { GoHome = { { Device.input.group.Back } } }` nei widget modali dei tool.
   - Disabilitare il popup di uscita con `G_reader_settings:saveSetting("back_to_exit", "disable")` + `flush()`.
   - In `FileManager`, per gli swipe orizzontali wrappare **`self.ui.onSwipeFM`** (che ha priorità su `ges_events`), controllando `(fc.page or 1) <= 1`.
6. **Wi-Fi su Android 4.4 non-root:**
   - `NetworkMgr:turnOnWifi()` apre intenzionalmente le impostazioni Wi-Fi Android; `os.execute("am broadcast ...")` da `org.koreader.launcher` (`u0_a20`) non ha permessi shell. Gestire la rete con `NetworkMgr` o stato corrente + feedback diagnostico chiaro.
7. **Trasferimento libri da PC/Calibre:**
   - Poiché `StickyHomeBridge` salta l'app Tolino nativa (`de.telekom.epub`), il modo più comodo per inviare nuovi EPUB da Calibre è **Calibre Wireless** in KOReader (🔧 Strumenti → Calibre → Connetti), oppure collegare via cavo quando il disco USB è montato / via ADB.
