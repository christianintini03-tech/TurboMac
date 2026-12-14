import SwiftUI
import AppKit

// MARK: - Colori di sistema (si adattano da soli a modalità chiara/scura e al colore d'accento scelto in macOS)

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    /// Colore diverso per modalità chiara e scura.
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

enum T {
    static let bg = Color(nsColor: .windowBackgroundColor)
    /// Riquadri raggruppati come in Impostazioni di Sistema: bianchi su grigio in chiaro, appena più chiari in scuro.
    static let group = Color.dynamic(light: .white, dark: NSColor.white.withAlphaComponent(0.055))
    static let card = Color(nsColor: .controlBackgroundColor)        // campi di testo
    static let cardHi = Color.primary.opacity(0.06)
    static let line = Color(nsColor: .separatorColor)
    static let sidebar = Color(nsColor: .underPageBackgroundColor)
    static let text = Color.primary
    static let sub = Color.secondary
    static let faint = Color(nsColor: .tertiaryLabelColor)
    static let accent = Color.accentColor
    static let accent2 = Color(hex: 0x8A5CFF)
    static let ok = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let brand = LinearGradient(colors: [Color(hex: 0x4C8DFF), Color(hex: 0x8A5CFF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let gradient = brand
    static let mono = Font.system(size: 11.5, design: .monospaced)
}

// MARK: - Rischio

enum Risk: String {
    case sicuro = "Sicuro", moderato = "Moderato", avanzato = "Avanzato"
    var color: Color {
        switch self {
        case .sicuro: return T.ok
        case .moderato: return T.warn
        case .avanzato: return T.danger
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .fixedSize()
    }
}

struct RiskBadge: View {
    let risk: Risk
    var body: some View { Badge(text: risk.rawValue, color: risk.color) }
}

// MARK: - Effetto vetro (Liquid Glass)

/// Solo lo stato dell'effetto vetro, come MenuBarState: le viste osservano questo e non tutte le impostazioni.
@MainActor final class LookState: ObservableObject {
    static let shared = LookState()
    @Published private(set) var glass: Bool
    init() { glass = AppSettings.shared.data.glass }
    func set(_ v: Bool) {
        guard v != glass else { return }
        glass = v
        if AppSettings.shared.data.glass != v { AppSettings.shared.data.glass = v }
    }
}

/// Sfondo semitrasparente della finestra, con lo stesso materiale e la stessa trasparenza della barra laterale.
/// Se in Accessibilità è attivo «Riduci trasparenza», macOS lo rende pieno da solo.
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        v.material = .sidebar
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Superficie dei riquadri: vetro Liquid Glass su macOS 26 e successivi, vetro smerigliato sulle versioni precedenti,
/// riquadro pieno se l'effetto è spento.
struct CardSurface: ViewModifier {
    let glass: Bool
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if glass {
            if #available(macOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            }
        } else {
            content
                .background(shape.fill(T.group))
                .overlay(shape.strokeBorder(T.line.opacity(0.6), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.04), radius: 1, y: 0.5)
        }
    }
}

// MARK: - Riquadro raggruppato

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    var accentBar: Color? = nil
    @ViewBuilder var content: () -> Content
    @ObservedObject private var look = LookState.shared
    var body: some View {
        HStack(spacing: 0) {
            if let bar = accentBar {
                RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: 3).padding(.vertical, 10).padding(.leading, 8)
            }
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(CardSurface(glass: look.glass))
    }
}

// MARK: - Icona in stile Impostazioni di Sistema

struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(color.gradient)
            )
    }
}

// MARK: - Testi

struct PageHeader: View {
    let title: String
    let subtitle: String
    var icon: String? = nil
    var color: Color = .accentColor
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let i = icon { SettingsIcon(symbol: i, color: color, size: 44) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 22, weight: .bold))
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SectionTitle: View {
    let text: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.system(size: 13, weight: .semibold))
            if let d = detail { Text(d).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.top, 10).padding(.leading, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Cosa fa:» / «Vantaggio:» in italiano semplice.
struct Explain: View {
    let what: String
    let benefit: String
    var whatLabel = "Cosa fa: "
    var benefitLabel = "Vantaggio: "
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            (Text(whatLabel).fontWeight(.medium).foregroundColor(.primary) + Text(what).foregroundColor(.secondary))
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            if !benefit.isEmpty {
                (Text(benefitLabel).fontWeight(.medium).foregroundColor(.primary) + Text(benefit).foregroundColor(.secondary))
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct Sub: View {
    let text: String
    var color: Color = T.sub
    var size: CGFloat = 12
    init(_ text: String, color: Color = T.sub, size: CGFloat = 12) {
        self.text = text; self.color = color; self.size = size
    }
    var body: some View {
        Text(text).font(.system(size: size)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Pulsanti nativi

extension View {
    /// Pulsante principale: colore d'accento di macOS.
    func primary() -> some View { buttonStyle(.borderedProminent) }
    /// Pulsante normale; con un colore (es. rosso) per le azioni delicate.
    func secondary(_ color: Color? = nil) -> some View { buttonStyle(.bordered).tint(color) }
}

// MARK: - Barre native

struct Bar: View {
    var value: Double   // 0...100
    var color: Color = T.accent
    var height: CGFloat = 6
    var body: some View {
        ProgressView(value: max(0, min(100, value)), total: 100)
            .progressViewStyle(.linear)
            .tint(color)
    }
}

func levelColor(_ pct: Double, warn: Double = 75, danger: Double = 90) -> Color {
    pct >= danger ? T.danger : (pct >= warn ? T.warn : T.accent)
}

// MARK: - Pagina con pannello di output

struct Page<Content: View>: View {
    let title: String
    let subtitle: String
    var output: OutputModel? = nil
    @ViewBuilder var content: () -> Content
    @ObservedObject private var look = LookState.shared
    var body: some View {
        let page = AppState.shared.page
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PageHeader(title: title, subtitle: subtitle, icon: page.icon, color: page.color).padding(.bottom, 6)
                    content()
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 24)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            if let o = output { OutputPanel(model: o) }
        }
        .background {
            if look.glass { WindowGlass().ignoresSafeArea() } else { T.bg.ignoresSafeArea() }
        }
        // Con il vetro anche la barra del titolo lascia vedere lo sfondo, invece di restare una fascia piena.
        .toolbarBackground(look.glass ? .hidden : .automatic, for: .windowToolbar)
        .navigationTitle(title)
    }
}

// MARK: - Pannello di output (log riga per riga)

@MainActor
final class OutputModel: ObservableObject {
    @Published var title = ""
    @Published var lines: [String] = []
    @Published var running = false
    @Published var visible = false

    nonisolated func log(_ line: String) {
        Task { @MainActor in self.lines.append(line) }
    }

    /// Esegue un'operazione lunga mostrando il log; il titolo diventa «… in corso» / «… terminato».
    func run(_ name: String, _ work: @escaping (_ log: @escaping (String) -> Void) async throws -> Void) {
        guard !running else {
            Dialog.info("Operazione in corso", "C'è già un'operazione in corso: attendi che finisca.")
            return
        }
        title = name + " — in corso…"
        lines = []
        running = true
        visible = true
        Task {
            var ok = true
            do {
                try await work { l in self.log(l) }
            } catch {
                ok = false
                self.log("Errore: \(error.localizedDescription)")
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.running = false
            self.title = name + (ok ? " — terminato" : " — non riuscito")
        }
    }
}

struct OutputPanel: View {
    @ObservedObject var model: OutputModel
    var body: some View {
        if model.visible {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if model.running { ProgressView().controlSize(.small) }
                    else { Image(systemName: "checkmark.circle.fill").foregroundStyle(T.ok) }
                    Text(model.title).font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button("Copia") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.lines.joined(separator: "\n"), forType: .string)
                    }.secondary().controlSize(.small)
                    Button("Chiudi") { model.visible = false }.secondary().controlSize(.small).disabled(model.running)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(model.lines.enumerated()), id: \.offset) { i, l in
                                Text(l).font(T.mono).foregroundStyle(.primary).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).id(i)
                            }
                        }
                        .padding(8)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.line, lineWidth: 0.5))
                    .onChange(of: model.lines.count) { n in
                        if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
                    }
                }
            }
            .padding(12)
            .frame(height: 220)
            .background(.bar)
            .overlay(Divider(), alignment: .top)
        }
    }
}

// MARK: - Dialoghi di conferma

enum Dialog {
    /// Chiede conferma prima di qualunque azione che cancella, sposta o modifica.
    @MainActor
    static func confirm(_ title: String, _ message: String, ok: String = "Continua", destructive: Bool = false) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = destructive ? .critical : .warning
        let b = a.addButton(withTitle: ok)
        if destructive { b.hasDestructiveAction = true }
        a.addButton(withTitle: "Annulla")
        return a.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func info(_ title: String, _ message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = .informational
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    /// Tre scelte: ritorna 0, 1 o 2 (2 = annulla).
    @MainActor
    static func choose(_ title: String, _ message: String, first: String, second: String) -> Int {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: first)
        a.addButton(withTitle: second)
        a.addButton(withTitle: "Annulla")
        switch a.runModal() {
        case .alertFirstButtonReturn: return 0
        case .alertSecondButtonReturn: return 1
        default: return 2
        }
    }

    @MainActor
    static func pickFolder(_ message: String, start: URL? = nil, prompt: String = "Scegli") -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.message = message
        p.prompt = prompt
        if let s = start { p.directoryURL = s }
        return p.runModal() == .OK ? p.url : nil
    }
}

// MARK: - Varie

func revealInFinder(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

func openURL(_ s: String) {
    if let u = URL(string: s) { NSWorkspace.shared.open(u) }
}

func openApp(_ path: String) {
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
}

func searchOnline(_ q: String) {
    var c = URLComponents(string: "https://www.bing.com/search")!
    c.queryItems = [URLQueryItem(name: "q", value: q)]
    if let u = c.url { NSWorkspace.shared.open(u) }
}

// MARK: - Disposizione a capo automatico (pulsanti che non stanno su una riga)

struct Flow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: min(width, maxW), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}
