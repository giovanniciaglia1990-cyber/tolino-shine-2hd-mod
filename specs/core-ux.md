# Specifica UX/UI Base — Tolino Shine 2 HD (`stickyhome.koplugin`)

Stato attuale implementato e funzionante sul dispositivo reale, derivato dalla specifica Sticky (`my_mod/specs/core-system.md` nel repo [reterminal-sticky-mod](https://github.com/giovanniciaglia1990-cyber/reterminal-sticky-mod)) e adattato all'hardware Tolino Shine 2 HD (`1072 × 1448`, 6" 300 PPI, luce frontale, tasto centrale fisico).

---

## 1. Layout Homepage — 20% / 60% / 20% (base logica `480×800` scalata 3:5)

- **Fascia Superiore — 20% (`y: 0–160`, solo informativa, non cliccabile):**
  - **Sinistra in alto:** ora grande `HH:MM` (aggiornata solo al cambio minuto con refresh `"fast"`).
  - **Destra in alto:** percentuale batteria reale + icona batteria + stato rete (`Offline` / `Wi-Fi OK`).
  - **Riga inferiore:** data italiana compatta (`Sab 26 Dic 2026`) a sinistra + settimana ISO 8601 (`W52`) a destra, stesso font, senza bordo.
  - Nessuna temperatura.
- **Fascia Centrale — 60% (`y: 160–640`, 4 pulsanti verticali neutri):**
  1. **`E-Reader`** → apre direttamente la libreria `/mnt/media_rw/sdcard1/Books`.
  2. **`Applicazioni`** → sotto-menu pulito (solo tool reali esistenti; attualmente: *Statistiche di Lettura*, *CrossPoint Sync*).
  3. **`Giochi`** → sotto-menu pulito (solo giochi reali esistenti; attualmente: *Sudoku*).
  4. **`Impostazioni`** → schermata essenziale (*Luce Frontale*, *Wi-Fi*, *Configura Sync Sudoku*, *Libreria / Menu KOReader*).
  - **Regola selezione neutra:** tutti i pulsanti restano bianchi con bordo nero all'avvio e ad ogni rientro in Home.
- **Fascia Inferiore — 20% (`y: 640–800`, Card "Riprendi Lettura"):**
  - Legge `ReadHistory` + `DocSettings` di KOReader (ignorando la guida `quickstart` interna).
  - Mostra formato (`EPUB`/`PDF`), titolo, barra progresso + `%`, stato Wi-Fi; 1 tap riapre subito il libro (istantaneo se già aperto sotto la Home, altrimenti via `ReaderUI:showReader(file)`).
  - Senza libri aperti: *"Nessun libro aperto — Tocca per aprire la Libreria"*.

---

## 2. Navigazione & Gesture (Coerenti su tutto il Tolino)

| Azione | Comportamento |
| :--- | :--- |
| **Tasto fisico centrale in basso** | Torna **sempre direttamente alla `Sticky Home`** (da libro aperto, `E-Reader`, `Sudoku`, sotto-menu, futuri tool), salvando prima lo stato. |
| **Swipe `SX → DX` (`east`)** | Vero **Back** (un livello indietro): nei sotto-menu torna in Home; in `E-Reader` (pag. 1) sale alla cartella padre o torna in Home; nei tool/giochi torna al menu del tool e poi al sotto-menu padre. **Disattivato durante la lettura di un libro** (non interferisce con lo sfoglio). |
| **Swipe dall'alto verso il basso** | Apre il **Centro di Controllo** (5 azioni rapide: `Notte`, `Pulisci (Full Refresh)`, `Wi-Fi`, `Luce Frontale 0/20/50/85%`, `Standby`). |
| **Swipe dal basso verso l'alto dentro i libri** | Resta il menu di lettura nativo di KOReader. |

---

## 3. Potenzialità e Aree di Evoluzione UX/UI (per la "Chat Madre")

Punti aperti da progettare ed evolvere nel nuovo progetto:
- **Sfruttamento del display 6" `1072 × 1448` (300 PPI):** oggi `Sticky Home` e `Sudoku` scalano `480×800` in 3:5 (`868×1448` centrato con margini laterali di ~102 px); valutare layout **full-width `1072×1448`** per sfruttare tutta la larghezza del 6" su Home, sotto-menu e nuovi tool (es. *Il Cantatore / Spartiti chitarra*, *Viaggiatore*, *Wordle*, *Spelling Bee*, *Dashboard / Note / Lettura*).
- **Copertina reale nella Card "Riprendi Lettura":** sostituire il box grigio `EPUB` con la thumbnail reale della copertina del libro (dalla cache copertine di KOReader).
- **Luce frontale fine:** slider/step più granulari nel Centro di Controllo (es. `0 / 10 / 25 / 45 / 70 / 100%`) + eventuale shortcut rapido.
- **Standby & Screensaver coerenti:** distinguere visivamente standby da Home (`STANDBY`), da E-Reader (copertina del libro), da Giochi (`IN PAUSA` anti-spoiler).
- **Catalogo nuovi tool sincronizzati con lo Sticky:** progettare UX, UI e modelli dati condivisi (via Cloudflare Worker + KV) per tutti i nuovi tool dell'ecosistema *Sticky (tasca) + Tolino (casa)*.
