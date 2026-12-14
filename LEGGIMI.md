# TurboMac

Versione per macOS di TurboPC: stesso aspetto, stesse regole (spiegazioni, conferme, Cestino invece di cancellare, cronologia).

## Compilare

Serve Xcode. Apri `TurboMac.xcodeproj` e premi ▶︎, oppure da Terminale:

```bash
./build.sh            # app Universal (chip Apple + Intel) in build/TurboMac.app
FAST=1 ./build.sh     # solo per questo Mac, più veloce
```

Il progetto usa una cartella sincronizzata: ogni file aggiunto in `Sources/` entra nel progetto da solo.
Firma attuale: locale («Sign to Run Locally»), runtime protetto attivo, sandbox disattivata. Questa build locale non è notarizzata.

## Struttura

- `Sources/Core/`: logica senza interfaccia (sistema, dischi, analisi cartella, pulizia, avvio, diagnosi, app, ottimizzazioni).
- `Sources/UI/`: pagine SwiftUI, tema e componenti (card, badge, pannello di output, dialoghi).
- `Resources/`: Info.plist (bundle `it.christian.turbomac`, solo italiano) ed entitlements (sandbox disattivata).
- `tools/make-icon.swift`: disegna l'icona in tutte le misure.

## Grafica

Stile nativo macOS: colori di sistema (modalità chiara e scura), barra laterale come Impostazioni di Sistema, colore d'accento `AccentColor` nel catalogo.

Effetto vetro (attivo di serie, si spegne in Cronologia e impostazioni): sotto ogni pagina c'è uno sfocato `NSVisualEffectView` (`WindowGlass` in `Theme.swift`) con lo stesso materiale della barra laterale (`.sidebar`). I riquadri (`Card`) usano `glassEffect` su macOS 26 e successivi, un materiale smerigliato sulle versioni precedenti, il riquadro pieno a effetto spento.

## Dati dell'app

In `~/Library/Application Support/TurboMac/`: `cronologia.log`, impostazioni, registro dell'ultima riorganizzazione, problemi eliminati dalla diagnosi, valori originali delle ottimizzazioni, servizi di avvio disattivati e copie di sicurezza dei rapporti di crash.

## Modalità di prova (per lo sviluppo)

- `TurboMac --foto <cartella> [--pagine home,folder] [--attesa 6]`: l'app fotografa le proprie pagine.
- `TurboMac --pagina folder --analizza <cartella>`: apre una pagina e analizza una cartella.
- `TurboMac --prova-cartella <cartella di prova>`: analisi, riorganizzazione + annullamento, duplicati e cartelle vuote nel Cestino.
- `--prova-pulizia <cartella di prova>`, `--prova-avvio`, `--prova-diagnosi`, `--prova-elenco <cartella>`, `--prova-varie`, `--prova-extra` (batteria, Time Machine, estensioni: sola lettura).
- `--aspetto chiaro|scuro`: forza l'aspetto per le foto; `--foto-menu <file.png>`: foto del pannello della barra dei menu.

Le prove che modificano qualcosa lavorano solo su cartelle e domini di prova.
