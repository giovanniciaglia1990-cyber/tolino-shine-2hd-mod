# Tolino Shine 2 HD Mod — Spazio di Progettazione UX, UI & Plugin ("Dispositivo da Casa")

Questo spazio è il riferimento centrale per il progetto **Dispositivo da Casa — Tolino Shine 2 HD**, compagno domestico del **Seeed reTerminal Sticky Mod** ([giovanniciaglia1990-cyber/reterminal-sticky-mod](https://github.com/giovanniciaglia1990-cyber/reterminal-sticky-mod), branch `xteink`) e di **Xteink X3**.

- **Repository GitHub (questo repo):** [giovanniciaglia1990-cyber/tolino-shine-2hd-mod](https://github.com/giovanniciaglia1990-cyber/tolino-shine-2hd-mod) (branch `main`)
- **Documento Master (Google Doc):** [INCUBATORE - Tolino Shine 2 HD Mod (Master)](https://docs.google.com/document/d/1bpa78NGv1Lh68rxBJ5y_tQlfsuA_tNCEksslyfc18cY/edit)
- **Cartella Cloud (Google Drive):** [TO READ THEM ALL / TOLINO-SHINE-2HD](https://drive.google.com/drive/folders/11oC1ZJY6Dul-PARLBcrdAmwcGj15btak)
- **Copia locale PC (Windows 11 / ADB):** `C:\Progetti\TOLINO-SHINE-2HD\`

Contiene tutta la documentazione hardware/software verificata sul dispositivo reale, le specifiche UX/UI, i prototipi, i sorgenti dei plugin KOReader (`.koplugin` in LuaJIT), il codice del ponte Android (`StickyHomeBridge`) e il riferimento del Cloudflare Worker (zero segreti).

## Struttura delle Cartelle

- `README.md` — Questo documento (Costituzione UX & mappa progetto).
- `specs/device-and-stack.md` — Scheda tecnica hardware/OS verificata, stack software (`KOReader v2023.10`, `StickyHomeBridge v1.3`) e **Gotchas Lua/E-Ink obbligatori** già risolti.
- `specs/core-ux.md` — Specifica della UX base attuale (Home 20/60/20, navigazione tasto centrale fisico vs swipe Back, Centro di Controllo, E-Reader, sotto-menu `Applicazioni` e `Giochi`).
- `specs/cloud-sync-protocol.md` — Protocollo condiviso Sticky ↔ Tolino via **Cloudflare Worker + KV** (`GET`/`PUT`/`409 Conflict`, merge monotonico) + setup **CrossPoint Sync** per la lettura.
- `prototypes/` — Prototipi HTML cliccabili (target `1072×1448` o `480×800` scalato) e anteprime PNG da validare prima di portare in Lua.
- `plugins/` — Sorgenti dei plugin KOReader custom (`stickyhome.koplugin`, `sudoku.koplugin`, futuri tool).
- `bridge/StickyHomeBridge/` — Sorgenti Java/XML dell'APK ponte `CATEGORY_HOME` (`12 KB`, zero permessi di rete).
- `worker/` — Riferimento del codice Cloudflare Worker (senza segreti).

## Costituzione UX & Regole Vincolanti (da rispettare in ogni chat)

1. **Hardware target**: Tolino Shine 2 HD (`ntx_6sl`), schermo 6" E-Ink Carta **300 PPI** (`1072 × 1448 px` verticale), touch capacitivo, **luce frontale integrata** *(no calore/warmth, no accelerometro IMU, no tasti fisici volta-pagina)*, ARMv7 32-bit, **Android 4.4.2 (API 19)**, firmware **16.2.0**, **no root**.
2. **Runtime & Avvio diretto**: **KOReader `v2023.10`** avviato automaticamente da **`StickyHomeBridge v1.3`** (salta launcher Tolino/KISS e apre subito la **Sticky Home 20/60/20**).
3. **Navigazione Coerente su Tutto il Dispositivo**:
   - **Tasto fisico centrale in basso** (`KEYCODE_BACK`, `[4] = "Back"` dentro KOReader): **sempre Home diretta (`Sticky Home`)** da qualsiasi schermata (libro aperto, libreria `E-Reader`, `Sudoku`, futuri tool), salvando prima lo stato. **Mai** mostrare `"Location history is empty"` o `"Vuoi uscire da KOReader?"`.
   - **Swipe `SX → DX` (`east`)**: vero **Back** (torna di un livello indietro: nei tool/sotto-menu risale alla schermata precedente; in `E-Reader` risale alla cartella padre o torna in Home; **dentro un libro aperto: zero interferenze sullo sfoglio**).
   - **Swipe dall'alto verso il basso**: **Centro di Controllo** (5 azioni rapide adattate all'hardware Tolino: `Notte`, `Pulisci`, `Wi-Fi`, `Luce Frontale`, `Standby`).
4. **Identità Visiva E-Ink (gemello da casa dello Sticky)**:
   - Stile **1-bit / scala di grigi ad alto contrasto**, **zero animazioni**, zero sfumature.
   - Base logica `480×800` scalata 3:5 (`1.81×`) per i tool condivisi con lo Sticky, oppure layout nativo 6" `1072×1448` quando serve più respiro (es. Spartiti/Cantatore, Note, Lettura).
   - Refresh `"fast"` con `"full"` periodico (~ogni 12 update); **zero refresh timer** se l'orologio non è mostrato a schermo.
   - **Regola selezione neutra in Home**: tutti i pulsanti bianchi con bordo nero al rientro in Home.
5. **Ecosistema & Zero Server 24/7**:
   - Lettura sincronizzata via **CrossPoint Sync** (`https://sync.crosspointreader.com`, `Binary`, `Auto sync = ON`).
   - Tool custom sincronizzati con **reTerminal Sticky** via **Cloudflare Worker + KV** gratuito (`Authorization: Bearer <TOKEN>` via Secret, mai committare file `*_config.json` o keystore `.jks`).
6. **Sicurezza & Manutenzione**:
   - Mai committare token/config locali o chiavi di firma (`*.jks`, `*_config.json`).
   - Tutti i file `.lua` devono essere **UTF-8 senza BOM**.
   - Mai sovrascrivere `onClose` di `FileManager` o `ReaderUI`.
7. **Workflow Git per Chat Remote / Agenti**:
   - Prima di iniziare: eseguire `git pull` sul branch `main`.
   - Al termine di ogni sessione UX, prototipo o modifica plugin: salvare/aggiornare i file in `specs/`, `prototypes/` e `plugins/`, poi eseguire `git add`, `git commit` e `git push` su `origin main`.
