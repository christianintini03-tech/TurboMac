# TurboMac

TurboMac è un'app nativa in Swift e SwiftUI per analizzare e gestire il Mac. È il progetto gemello di [TurboPC per Windows](https://github.com/christianintini03-tech/TurboPC).

- Monitora CPU, memoria e archiviazione.
- Analizza le cartelle e individua file grandi e duplicati.
- Gestisce elementi di avvio e segnala problemi recenti.
- Mostra un'anteprima prima delle operazioni di pulizia.

## Compilazione

Il target è macOS 13 o successivo. Per compilare serve Xcode con un SDK macOS 26 o successivo. Apri `TurboMac.xcodeproj` in Xcode oppure esegui `./build.sh`: la build Release universale (Apple Silicon e Intel) sarà in `build/TurboMac.app`.

La build locale è firmata ad hoc, non notarizzata. Alcune operazioni richiedono permessi aggiuntivi, richiesti quando servono. Vedi [LEGGIMI.md](LEGGIMI.md) per i dettagli e le modalità di prova.
