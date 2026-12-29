# Protocollo Cloud Sync — Tolino Shine 2 HD ↔ reTerminal Sticky

Architettura **zero server domestici 24/7**, basata esclusivamente su servizi cloud gratuiti compatibili sia con **ESP32-S3 (Sticky)** sia con **KOReader `v2023.10` / LuaSec (Tolino)**.

---

## 1. Sincronizzazione Lettura (Libri)
- **Server:** `https://sync.crosspointreader.com` (protocollo KOSync nativo di KOReader `Progress sync`)
- **Configurazione verificata su Tolino (`settings.reader.lua`):**
  - `Document Matching`: **`Filename`** (`checksum_method = 1`) — confermato live che **CrossPlay / reTerminal Sticky** carica sull'hash del nome file (`md5("NomeLibro.epub")`).
  - `Auto sync`: **`OFF`** (`auto_sync = false`) — **obbligatorio su Android 4.4.2** per evitare il blocco del thread UI oltre i 5 s (ANR/crash) all'apertura di un libro dalla preview Home. Usare *Pull/Push progress* manuale a libro aperto.
  - `sync_forward = 1` (PROMPT), `sync_backward = 1` (PROMPT), `wifi_enable_action = "prompt"`.
  - **Regola "File Gemello":** stesso nome file `.epub` esatto (e preferibilmente stesso file byte-per-byte) su Sticky e Tolino.
- **Nota `crosspoint.koplugin`:** disattivato su `v2023.10` (spostato in `plugins_disabled/crosspoint.koplugin`) perché il suo worker in sottoprocesso (`turbo/sockaddr`) crashava sempre; la sincronizzazione posizione di lettura passa interamente da `Progress sync` nativo.

---

## 2. Sincronizzazione Tool Custom — Pattern Cloudflare Worker + KV

- **Infrastruttura:** Cloudflare Worker gratuito (`100.000 req/giorno`, zero redirect `302`, TLS 1.2/1.3 diretto) + **Cloudflare KV Namespace**.
- **Endpoint attivo (pilota Sudoku):**
  - `https://sudoku-sync.giovanni-ciaglia1990.workers.dev/api/sudoku/state`
  - KV Binding: `SUDOKU_KV` (chiave `sudoku_state_v1`)
  - Secret: `SUDOKU_SYNC_TOKEN`
- **Estensione a nuovi tool:** aggiungere route dedicate sullo stesso Worker (es. `/api/viaggiatore/state`, `/api/cantatore/state`, `/api/wordle/state`) con chiavi KV separate (o KV/Worker dedicati), mantenendo lo stesso identico protocollo.

### Contratto HTTP Standard
- **Header obbligatori:**
  - `authorization: Bearer <TOKEN>` *(lowercase in LuaSocket!)*
  - `content-type: application/json` (su `PUT`)
  - `content-length: <bytes>` (su `PUT`)
  - `connection: close`
- **`GET /api/<tool>/state`:**
  - `200 OK`: restituisce il JSON salvato.
  - `404 Not Found`: slot ancora vuoto.
  - `401 Unauthorized`: token mancante o non valido.
- **`PUT /api/<tool>/state`:**
  - Confronta `incoming.updated_at` vs `existing.updated_at` (epoch Unix UTC in secondi).
  - Se `incoming.updated_at >= existing.updated_at` (o KV vuoto) → salva e risponde `200 OK`.
  - Altrimenti → risponde **`409 Conflict`** restituendo nel body il JSON remoto più recente.

### Regole Client Obbligatorie (Tolino & Sticky)
1. **Sempre `GET` prima di `PUT`.**
2. **Merge monotonico** per record/statistiche/storici (non perdere mai dati di uno dei due dispositivi).
3. **Last-Write-Wins** (`updated_at`) per lo stato della sessione/partita attiva.
4. Quando il client deve salvare mosse o record nuovi/migliori, imposta `updated_at = max(os.time(), remote.updated_at + 1)`.
5. Su **`409 Conflict`**: riesegue il merge col payload restituito e ritenta `PUT` 1 volta se il merge contiene novità.
6. **Diagnostica trasparente:** mostrare sempre a schermo i codici HTTP reali (`GET 200 -> PUT 200 OK`) o l'errore TLS/socket letterale; non confermare mai l'invio se `PUT` non risponde `200`/`204`.
7. **Sicurezza:** credenziali salvate solo nei file locali `koreader/settings/<tool>_sync_config.json` (Tolino) e `/<tool>/sync_config.json` (Sticky), mai committati in Git.
