import SwiftUI
import AppKit

enum PageID: String, CaseIterable, Identifiable {
    case home, clean, tweaks, startup, processes, apps, storage, folder, diagnosis, battery, extensions, updates, repair, network, tools, history
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .clean: return "Pulizia"
        case .tweaks: return "Ottimizzazioni"
        case .startup: return "Avvio automatico"
        case .processes: return "Processi"
        case .apps: return "App installate"
        case .storage: return "Archiviazione"
        case .folder: return "Analisi cartella"
        case .diagnosis: return "Diagnosi problemi"
        case .battery: return "Batteria"
        case .extensions: return "Estensioni e plug-in"
        case .updates: return "Aggiornamenti"
        case .repair: return "Protezione e riparazione"
        case .network: return "Rete"
        case .tools: return "Strumenti"
        case .history: return "Cronologia e impostazioni"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .clean: return "sparkles"
        case .tweaks: return "slider.horizontal.3"
        case .startup: return "power"
        case .processes: return "cpu"
        case .apps: return "square.grid.2x2"
        case .storage: return "internaldrive"
        case .folder: return "folder.badge.gearshape"
        case .diagnosis: return "stethoscope"
        case .battery: return "battery.75percent"
        case .extensions: return "puzzlepiece.extension.fill"
        case .updates: return "arrow.triangle.2.circlepath"
        case .repair: return "lock.shield"
        case .network: return "network"
        case .tools: return "wrench.and.screwdriver"
        case .history: return "clock.arrow.circlepath"
        }
    }

    /// Colore dell'icona nella barra laterale (stile Impostazioni di Sistema).
    var color: Color {
        switch self {
        case .home: return Color(hex: 0x4C8DFF)
        case .clean: return .pink
        case .tweaks: return .purple
        case .startup: return .orange
        case .processes: return .green
        case .apps: return .blue
        case .storage: return .gray
        case .folder: return .teal
        case .diagnosis: return .red
        case .battery: return Color(hex: 0x34C759)
        case .extensions: return Color(hex: 0x5E5CE6)
        case .updates: return .indigo
        case .repair: return Color(hex: 0x30B35A)
        case .network: return .cyan
        case .tools: return Color(hex: 0x8E8E93)
        case .history: return .brown
        }
    }

    var section: String? {
        switch self {
        case .clean: return "Ottimizza"
        case .processes: return "Gestisci"
        case .diagnosis: return "Sistema"
        default: return nil
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    @Published var page: PageID = .home

    init() {
        // Per le prove: TurboMac --pagina folder
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--pagina"), i + 1 < args.count, let p = PageID(rawValue: args[i + 1]) {
            page = p
        }
    }

    func go(_ p: PageID) { page = p }
}

@main
struct TurboMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    // Solo lo stato dell'icona: osservare tutte le impostazioni faceva ricostruire le scene a ogni modifica (crash in ciclo).
    @ObservedObject var menuBar = MenuBarState.shared

    var body: some Scene {
        // Una sola finestra principale: «Apri TurboMac» dalla barra dei menu la riporta in primo piano.
        Window("TurboMac", id: "main") {
            RootView()
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            // Menu «Vai» con le scorciatoie ⌘1…⌘9 come nelle app di Apple.
            CommandMenu("Vai") {
                ForEach(Array(PageID.allCases.enumerated()), id: \.element) { i, p in
                    if i < 9 {
                        Button(p.title) { AppState.shared.go(p) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    } else {
                        Button(p.title) { AppState.shared.go(p) }
                    }
                }
            }
        }

        MenuBarExtra(isInserted: Binding(get: { menuBar.inserted }, set: { menuBar.set($0) })) {
            MenuBarPanel()
        } label: {
            Image(systemName: "bolt.fill")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Segue l'aspetto di macOS (chiaro/scuro). Solo per le prove: --aspetto chiaro|scuro
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--aspetto"), i + 1 < a.count {
            NSApp.appearance = NSAppearance(named: a[i + 1] == "scuro" ? .darkAqua : .aqua)
        }
        Task { @MainActor in
            SmartBoost.shared.start()
            CleanReminder.shared.start()
            SelfTest.runIfRequested()
            SelfSnapshot.runIfRequested()
        }
    }
    /// Con l'icona nella barra dei menu TurboMac resta attivo anche a finestra chiusa (serve anche per il promemoria).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AppSettings.shared.data.menuBar }
}

struct RootView: View {
    @ObservedObject var state = AppState.shared

    var body: some View {
        NavigationSplitView {
            Sidebar(state: state)
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 300)
        } detail: {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder var content: some View {
        switch state.page {
        case .home: HomeView()
        case .clean: CleanupView()
        case .tweaks: TweaksView()
        case .startup: StartupView()
        case .processes: ProcessesView()
        case .apps: AppsView()
        case .storage: StorageView()
        case .folder: FolderView()
        case .diagnosis: DiagnosticsView()
        case .battery: BatteryView()
        case .extensions: ExtensionsView()
        case .updates: UpdatesView()
        case .repair: ActionsPage(kind: .repair)
        case .network: ActionsPage(kind: .network)
        case .tools: ActionsPage(kind: .tools)
        case .history: HistoryView()
        }
    }
}

struct AppLogo: View {
    var size: CGFloat = 38
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(T.brand)
            BoltShape().fill(Color.white).padding(size * 0.2)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
    }
}

/// Il fulmine di TurboPC, in coordinate da 0 a 1.
struct BoltShape: Shape {
    func path(in r: CGRect) -> Path {
        let pts: [(CGFloat, CGFloat)] = [(0.60, 0.02), (0.16, 0.58), (0.46, 0.58), (0.36, 0.98), (0.84, 0.40), (0.53, 0.40), (0.66, 0.02)]
        var p = Path()
        for (i, pt) in pts.enumerated() {
            let c = CGPoint(x: r.minX + pt.0 * r.width, y: r.minY + pt.1 * r.height)
            if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        p.closeSubpath()
        return p
    }
}

/// Barra laterale nativa (traslucida), con le icone colorate come in Impostazioni di Sistema.
struct Sidebar: View {
    @ObservedObject var state: AppState

    var groups: [(String?, [PageID])] {
        var out: [(String?, [PageID])] = []
        for p in PageID.allCases {
            if let s = p.section { out.append((s, [p])) }
            else if out.isEmpty { out.append((nil, [p])) }
            else { out[out.count - 1].1.append(p) }
        }
        return out
    }

    var body: some View {
        List(selection: Binding<PageID?>(get: { state.page }, set: { if let p = $0 { state.go(p) } })) {
            HStack(spacing: 10) {
                AppLogo(size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("TurboMac").font(.system(size: 14, weight: .semibold))
                    Text("Pulizia e ottimizzazione").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)

            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                Section {
                    ForEach(g.1) { p in
                        Label {
                            Text(p.title)
                        } icon: {
                            SettingsIcon(symbol: p.icon, color: p.color, size: 20)
                        }
                        .tag(p)
                    }
                } header: {
                    if let h = g.0 { Text(h) }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Text(SystemInfo.osName).font(.system(size: 11)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 10)
        }
    }
}

// MARK: - Modalità prova: l'app fotografa la propria finestra (non serve il permesso di registrazione schermo).
//   TurboMac --foto <cartella> [--pagine home,folder] [--attesa 6]
@MainActor
enum SelfSnapshot {
    static func runIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--foto"), i + 1 < a.count else { return }
        let dir = URL(fileURLWithPath: a[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var pages = PageID.allCases.map(\.rawValue)
        if let j = a.firstIndex(of: "--pagine"), j + 1 < a.count { pages = a[j + 1].split(separator: ",").map(String.init) }
        var wait: Double = 5
        if let j = a.firstIndex(of: "--attesa"), j + 1 < a.count, let w = Double(a[j + 1]) { wait = w }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            for p in pages {
                guard let page = PageID(rawValue: p) else { continue }
                AppState.shared.go(page)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                capture(to: dir.appendingPathComponent("\(p).png"))
            }
            if !a.contains("--resta") { NSApp.terminate(nil) }
        }
    }

    static func capture(to url: URL) {
        guard let win = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !String(describing: type(of: $0)).contains("StatusBar") }),
              let view = win.contentView?.superview ?? win.contentView else { return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Stato dell'icona nella barra dei menu, separato dalle altre impostazioni.
@MainActor
final class MenuBarState: ObservableObject {
    static let shared = MenuBarState()
    @Published private(set) var inserted: Bool

    init() { inserted = AppSettings.shared.data.menuBar }

    /// Scrive solo se il valore cambia davvero: SwiftUI richiama questo metodo anche durante gli aggiornamenti.
    func set(_ v: Bool) {
        guard v != inserted else { return }
        inserted = v
        if AppSettings.shared.data.menuBar != v { AppSettings.shared.data.menuBar = v }
    }
}
