import AppKit
import TTYAttention
import TTYIntegrations
import TTYPty
import TTYTheme

/// One pane the Running section reads: its process and recent text.
struct RunningPane {
    let key: ObjectIdentifier
    let title: String
    weak var view: TerminalView?
}

/// The Running section: for each pane, the servers its programs run -- a
/// dev server named after what was typed, with a link to open it -- the
/// local stack it talks to, and a port it could not take.
///
/// Read with libproc on the beat: every second while the section is open,
/// every few seconds while the panel or a directory bar needs the links,
/// and never otherwise.
@MainActor
final class RunningView: NSView, PanelBody {
    var view: NSView { self }
    let title = "Running"
    let badge: String? = nil
    var onChange: (() -> Void)?
    /// The panes to read, across every tab: a dev server usually runs in a
    /// tab the user is not looking at.
    var panes: (() -> [RunningPane])?
    var now: () -> Date = Date.init
    /// The container publishing a port, so a connection to it is named.
    var containerForPort: ((Int) -> String?)?

    var isActive = false
    var isExpanded = false {
        didSet { if isExpanded != oldValue, isExpanded, isEnabled { scan() } }
    }
    /// The `ports` setting. Off, no process is read.
    var isEnabled = true {
        didSet {
            guard !isEnabled, oldValue else { return }
            networks = []
            onChange?()
        }
    }

    private(set) var networks: [(pane: RunningPane, network: PaneNetwork)] = []
    /// Each pane's screen text as last read, and the output count it was
    /// read at.
    private var screens: [ObjectIdentifier: (generation: Int, text: String)] = [:]
    /// The URL each pane's server printed, kept after it scrolls away.
    private var printed: [String: URL] = [:]
    private var recency = Recency<String, Int>()
    private var beat = 0
    private var scanning = false
    private var theme: ResolvedTheme?
    /// The theme's own drawings, for the parts it redraws.
    private var icons: ThemeIcons?
    private var showsHosts = false
    private var rows: [(rect: CGRect, action: Action)] = []
    private var clients: [String: String] = [:]
    private var tracking: NSTrackingArea?
    private let queue = DispatchQueue(label: "scry.running", qos: .utility)

    private enum Action {
        case open(URL)
        case connections(port: Int, pid: pid_t)
        case toggleHosts
    }

    override var isFlipped: Bool { true }

    // MARK: - PanelBody

    var hasContent: Bool { networks.contains { !$0.network.isEmpty } }

    var mark: SectionMark {
        let conflict = networks.contains { $0.network.conflict != nil }
        let servers = networks.flatMap(\.network.servers)
        let label: String? =
            switch servers.count {
            case 0: nil
            case 1: ":\(servers[0].port)"
            default: "\(servers.count) ports"
            }
        let starting = servers.contains(where: \.starting)
        return SectionMark(state: conflict ? .failed : starting ? .working : .idle, label: label)
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        icons = ThemeIcons(theme.icons)
        needsDisplay = true
    }

    func follow(directory: String?, repository: String?) {}

    /// Called on the window's beat. `linksWanted`: a directory bar shows
    /// the dev server's link, so the panes are read now and then even with
    /// the panel closed.
    func tick(linksWanted: Bool) {
        guard isEnabled else { return }
        beat += 1
        if isExpanded || ((isActive || linksWanted) && beat % 5 == 0) { scan() }
    }

    /// Reads every pane's processes and sockets off the main thread.
    func scan() {
        guard !scanning, let panes = panes?() else { return }
        scanning = true
        // A pane's screen is read again only once it has printed since the
        // last read: reading every cell of every pane each second was most
        // of what an idle window spent.
        let inputs = panes.compactMap { pane -> (RunningPane, pid_t, String)? in
            guard let view = pane.view else { return nil }
            let generation = view.session.outputGeneration
            if let cached = screens[pane.key], cached.generation == generation {
                return (pane, view.session.process.pid, cached.text)
            }
            let text = view.recentText()
            screens[pane.key] = (generation, text)
            return (pane, view.session.process.pid, text)
        }
        let live = Set(panes.map(\.key))
        screens = screens.filter { live.contains($0.key) }
        queue.async { [weak self] in
            let read = inputs.map { ($0.0, PaneNetwork.read(root: $0.1, output: $0.2)) }
            Task { @MainActor in self?.receive(read) }
        }
    }

    private func receive(_ read: [(RunningPane, PaneNetwork)]) {
        scanning = false
        var networks = read
        // A URL a server printed outlives the screen it was printed on.
        for index in networks.indices {
            let key = "\(networks[index].0.key.hashValue)"
            for server in networks[index].1.servers.indices {
                let port = networks[index].1.servers[server].port
                guard let url = networks[index].1.servers[server].url else { continue }
                let memory = key + ":\(port)"
                if url.path != "/" || url.scheme == "https" {
                    printed[memory] = url
                } else if let kept = printed[memory] {
                    networks[index].1.servers[server].url = kept
                }
            }
        }
        if printed.count > 128 { printed.removeAll() }
        // A tunnel often runs in another pane from the server it forwards:
        // match them across every pane read.
        let tunnels = networks.flatMap(\.1.tunnels)
        for index in networks.indices {
            for server in networks[index].1.servers.indices {
                let port = networks[index].1.servers[server].port
                if let tunnel = tunnels.first(where: { $0.port == port }) {
                    networks[index].1.servers[server].exposure = .public(tunnel.url)
                }
            }
        }
        if networks.contains(where: { $0.1.servers.contains { $0.exposure == .network } }) {
            lanAddress = LocalNetwork.address()
        }
        var values: [String: Int] = [:]
        for (pane, network) in networks {
            for server in network.servers { values["\(pane.key.hashValue):\(server.port)"] = server.connections }
        }
        if !recency.update(values, at: now()).isEmpty { animate() }
        let changed =
            networks.map(\.1) != self.networks.map(\.network)
            || networks.map(\.0.title) != self.networks.map(\.pane.title)
        self.networks = networks.map { (pane: $0.0, network: $0.1) }
        if changed {
            needsDisplay = true
            onChange?()
        }
    }

    /// The dev server for a pane, for its directory bar and ⌘⇧O.
    func primary(for view: TerminalView) -> PaneNetwork.Server? {
        networks.first { $0.pane.key == ObjectIdentifier(view) }?.network.primary
    }

    /// The URL ⌘⇧O opens for a pane, read now if it was not read lately.
    func devServerURL(for view: TerminalView, among tab: [TerminalView]) -> URL? {
        if let url = primary(for: view)?.url { return url }
        // The tab's only server, when the focused pane has none.
        let servers = tab.compactMap { primary(for: $0) }.filter { $0.url != nil }
        if servers.count == 1 { return servers[0].url }
        let network = PaneNetwork.read(root: view.session.process.pid, output: view.recentText())
        return network.primary?.url
    }

    // MARK: - Layout and drawing

    private let pad: CGFloat = 14
    private let rowHeight: CGFloat = 28
    private let serverHeight: CGFloat = 44

    var preferredHeight: CGFloat {
        var height: CGFloat = 6
        for (_, network) in networks where !network.isEmpty {
            height += 20 + CGFloat(network.servers.count) * (serverHeight + 4)
            if network.conflict != nil { height += rowHeight + 4 }
            height += CGFloat(network.localPeers.count) * 20
            if !network.remoteHosts.isEmpty {
                height += 20 + (showsHosts ? CGFloat(network.remoteHosts.count) * 18 : 0)
            }
            height += 6
        }
        return height + 4
    }

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }

    override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        rows = []
        var y: CGFloat = 6
        let date = now()
        for (pane, network) in networks where !network.isEmpty {
            text(Untrusted.text(pane.title, limit: 80), at: CGPoint(x: pad, y: y + 2), size: 11, colour: p.ink(0.45))
            y += 20
            for server in network.servers {
                drawServer(
                    server, pane: pane, at: y,
                    glow: recency.glow(of: "\(pane.key.hashValue):\(server.port)", at: date, fade: Self.burst), p)
                y += serverHeight + 4
            }
            if let port = network.conflict {
                let holder = networks.first {
                    $0.pane.key != pane.key && $0.network.servers.contains { $0.port == port }
                }
                let rect = CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: rowHeight)
                p.removed.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
                // The same server, its light red: the port it wanted is taken.
                let pixel = PixelArt.pixel(1, scale: window?.backingScaleFactor ?? 2)
                let size = PixelArt.size(of: icons?.rows(.server) ?? PixelArt.tower, pixel: pixel)
                let origin = CGPoint(x: rect.minX + 8, y: (rect.midY - size.height / 2).rounded())
                drawServer(at: origin, pixel: pixel, light: p.removed, fading: false, p)
                let who =
                    holder.map { "held by " + Untrusted.text($0.pane.title, limit: 40) } ?? "held by another program"
                text(
                    ":\(port) in use · \(who)", at: CGPoint(x: rect.minX + 26, y: rect.minY + 7), size: 11.5,
                    colour: p.ink(0.85))
                y += rowHeight + 4
            }
            for peer in network.localPeers {
                let holder = networks.first { $0.network.servers.contains { $0.port == peer.port } }
                let name =
                    holder.map { Untrusted.text($0.pane.title, limit: 40) }
                    ?? containerForPort?(peer.port).map { Untrusted.text($0, limit: 40) + " (container)" }
                    ?? "localhost"
                let line = "→  :\(peer.port)  \(name)" + (peer.count > 1 ? "  ×\(peer.count)" : "")
                text(line, at: CGPoint(x: pad + 8, y: y + 2), size: 11, colour: p.ink(0.65), mono: true)
                y += 20
            }
            if !network.remoteHosts.isEmpty {
                let rect = CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: 18)
                rows.append((rect, .toggleHosts))
                let total = network.remoteHosts.values.reduce(0, +)
                text(
                    (showsHosts ? "▾ " : "▸ ") + "Other hosts · \(network.remoteHosts.count)"
                        + (total > network.remoteHosts.count ? " (\(total) connections)" : ""),
                    at: CGPoint(x: pad + 2, y: y + 2), size: 11, colour: p.ink(0.45))
                y += 20
                if showsHosts {
                    // Addresses as numbers: a reverse lookup for each would
                    // announce it to the resolver.
                    for (address, count) in network.remoteHosts.sorted(by: { $0.value > $1.value }) {
                        text(
                            "\(address)" + (count > 1 ? "  ×\(count)" : ""), at: CGPoint(x: pad + 16, y: y + 1),
                            size: 10.5,
                            colour: p.ink(0.55), mono: true)
                        y += 18
                    }
                }
            }
            y += 6
        }
    }

    /// A server row: the pixel server with its light -- amber while it
    /// boots, green once the port is open -- who can reach it, and where
    /// A server, the theme's or the built-in, its lights in `light`: from
    /// bright to dim down the bays when `fading`, as a running server's
    /// are, or all bright, as a conflict's.
    private func drawServer(
        at origin: CGPoint, pixel: CGFloat, light: NSColor, fading: Bool, _ p: ChangesView.Palette
    ) {
        let strengths: [CGFloat] = fading ? [1, 0.6, 0.35] : [1, 1, 1]
        if let icons, let rows = icons.rows(.server) {
            let roles: [Character: NSColor] = [
                "l": light.withAlphaComponent(strengths[0]), "m": light.withAlphaComponent(strengths[1]),
                "n": light.withAlphaComponent(strengths[2]),
            ]
            PixelArt.draw(rows, colours: icons.colours(.server, roles: roles), at: origin, pixel: pixel)
            return
        }
        PixelArt.draw(
            PixelArt.tower, colours: PixelArt.towerColours(ink: p.ink, paper: p.paper), at: origin, pixel: pixel)
        for (index, spot) in PixelArt.towerLights.enumerated() {
            light.withAlphaComponent(strengths[index]).setFill()
            CGRect(
                x: origin.x + CGFloat(spot.0) * pixel, y: origin.y + CGFloat(spot.1) * pixel, width: pixel,
                height: pixel
            ).fill()
        }
    }

    /// to open it. Pixels run along the cable when its connections change.
    private func drawServer(
        _ server: PaneNetwork.Server, pane: RunningPane, at y: CGFloat, glow: Double, _ p: ChangesView.Palette
    ) {
        let rect = CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: serverHeight)
        p.ink(server.isDevServer ? 0.07 : 0.04).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()

        let pixel = PixelArt.pixel(2, scale: window?.backingScaleFactor ?? 2)
        let size = PixelArt.size(of: icons?.rows(.server) ?? PixelArt.tower, pixel: pixel)
        let origin = CGPoint(x: rect.minX + 8, y: (rect.midY - size.height / 2).rounded())
        drawServer(at: origin, pixel: pixel, light: server.starting ? p.mixed : p.added, fading: true, p)

        // The cable: dashed, with pixels running out along it while a
        // change in connections is fresh.
        let cableY = (rect.midY).rounded()
        let cableStart = origin.x + size.width + 3
        let cableEnd = cableStart + 14
        p.ink(0.22).setFill()
        var dash = cableStart
        while dash < cableEnd {
            CGRect(x: dash, y: cableY, width: pixel * 2, height: pixel).fill()
            dash += pixel * 3
        }
        if glow > 0 {
            let travel = CGFloat(1 - glow) * 4
            for offset in [0, 0.5] as [CGFloat] {
                let t = (travel + offset).truncatingRemainder(dividingBy: 1)
                let x = (cableStart + (cableEnd - cableStart) * t) / pixel
                p.added.withAlphaComponent(CGFloat(glow)).setFill()
                CGRect(x: x.rounded() * pixel, y: cableY - pixel / 2, width: pixel * 2, height: pixel * 2).fill()
            }
        }

        var x = cableEnd + 6
        let top = rect.minY + 6
        x +=
            text(
                Untrusted.text(server.label, limit: 40), at: CGPoint(x: x, y: top), size: 12, colour: p.ink(0.9),
                weight: .semibold) + 8
        drawExposure(server.exposure, starting: server.starting, at: CGPoint(x: x, y: top + 1), p)

        // Where to open it: here, and from elsewhere when it can be reached.
        var line = CGPoint(x: cableEnd + 6, y: top + 17)
        var links: [(String, URL)] = []
        if let url = server.url {
            links.append(((url.host ?? "localhost") + ":\(server.port)" + (url.path.count > 1 ? url.path : ""), url))
        }
        switch server.exposure {
        case .network:
            if let address = lanAddress, let url = URL(string: "http://\(address):\(server.port)/"), server.url != nil {
                links.append(("\(address):\(server.port)", url))
            }
        case .public(let url?):
            links.append((url.host ?? url.absoluteString, url))
        default:
            break
        }
        if links.isEmpty {
            text(":\(server.port)", at: line, size: 11, colour: p.ink(0.6), mono: true)
        }
        for (index, link) in links.enumerated() {
            let colour = server.starting ? p.ink(0.45) : index == 0 ? p.accent : p.ink(0.6)
            let width = text(Untrusted.text(link.0, limit: 60), at: line, size: 11, colour: colour, mono: true)
            rows.append((CGRect(x: line.x - 2, y: line.y - 2, width: width + 4, height: 16), .open(link.1)))
            line.x += width + 10
        }

        let right = rect.maxX - 9
        if server.starting {
            let width = textWidth("starting", size: 10.5)
            text("starting", at: CGPoint(x: right - width, y: top + 1), size: 10.5, colour: p.ink(0.45))
        } else if server.connections > 0 {
            let label = "\(server.connections) conn"
            let width = textWidth(label, size: 10.5)
            text(label, at: CGPoint(x: right - width, y: top + 1), size: 10.5, colour: p.ink(0.55))
            rows.append(
                (
                    CGRect(x: right - width - 4, y: rect.minY, width: width + 8, height: 20),
                    .connections(port: server.port, pid: server.pid)
                ))
        }
    }

    /// Who can reach a server, as a small labelled chip: this machine,
    /// the network it is on, or anyone through a tunnel. The last two are
    /// what a user wants to know before leaving a server running.
    private func drawExposure(
        _ exposure: PaneNetwork.Exposure, starting: Bool, at point: CGPoint, _ p: ChangesView.Palette
    ) {
        let (label, colour): (String, NSColor) =
            switch exposure {
            case .local: ("local", p.ink(0.45))
            case .network: ("network", p.mixed)
            case .public: ("public", p.removed)
            }
        let font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        let string = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: colour])
        let width = ceil(string.size().width)
        let chip = CGRect(x: point.x, y: point.y - 1, width: width + 18, height: 15)
        colour.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
        drawExposureGlyph(
            exposure, in: CGRect(x: chip.minX + 4, y: chip.minY + 3.5, width: 8, height: 8), colour: colour)
        string.draw(at: CGPoint(x: chip.minX + 14, y: chip.minY + 1.5))
    }

    /// A house for this machine, rising bars for the network, a globe for
    /// the world: drawn, so they need no symbol font.
    private func drawExposureGlyph(_ exposure: PaneNetwork.Exposure, in box: CGRect, colour: NSColor) {
        colour.setStroke()
        colour.setFill()
        let path = NSBezierPath()
        path.lineWidth = 1.1
        switch exposure {
        case .local:
            path.move(to: CGPoint(x: box.minX, y: box.midY))
            path.line(to: CGPoint(x: box.midX, y: box.minY))
            path.line(to: CGPoint(x: box.maxX, y: box.midY))
            path.move(to: CGPoint(x: box.minX + 1.5, y: box.midY - 0.5))
            path.line(to: CGPoint(x: box.minX + 1.5, y: box.maxY))
            path.line(to: CGPoint(x: box.maxX - 1.5, y: box.maxY))
            path.line(to: CGPoint(x: box.maxX - 1.5, y: box.midY - 0.5))
            path.stroke()
        case .network:
            for (index, height) in [3.0, 5.5, 8.0].enumerated() {
                CGRect(x: box.minX + CGFloat(index) * 3, y: box.maxY - height, width: 2, height: height).fill()
            }
        case .public:
            path.appendOval(in: box)
            path.move(to: CGPoint(x: box.minX, y: box.midY))
            path.line(to: CGPoint(x: box.maxX, y: box.midY))
            path.appendOval(in: box.insetBy(dx: 2.2, dy: 0))
            path.stroke()
        }
    }

    /// How long a change in a server's connections animates its cable.
    private static let burst: TimeInterval = 2.5
    private var burstTimer: Timer?

    /// Ticks while a cable carries pixels, and only then.
    private func animate() {
        guard burstTimer == nil, window != nil, !isHiddenOrHasHiddenAncestor, isExpanded else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsDisplay = true
                if (self.recency.glowEnds(fade: Self.burst) ?? .distantPast) <= self.now() {
                    self.burstTimer?.invalidate()
                    self.burstTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        burstTimer = timer
    }

    /// This Mac's address on its network, read once a scan.
    private var lanAddress: String?

    @discardableResult
    private func text(
        _ string: String, at point: CGPoint, size: CGFloat, colour: NSColor, weight: NSFont.Weight = .regular,
        mono: Bool = false
    ) -> CGFloat {
        let font =
            mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour])
        let width = min(ceil(attributed.size().width), max(0, bounds.width - point.x - pad))
        attributed.draw(
            with: CGRect(x: point.x, y: point.y, width: width, height: ceil(attributed.size().height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return width
    }

    private func textWidth(_ string: String, size: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size)]).size().width)
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = rows.first(where: { $0.rect.contains(point) }) else {
            toolTip = nil
            NSCursor.arrow.set()
            return
        }
        switch hit.action {
        case .open(let url):
            toolTip = "Open " + url.absoluteString + " (⌘⇧O)"
            NSCursor.pointingHand.set()
        case .connections(let port, let pid):
            NSCursor.arrow.set()
            toolTip = clients["\(port)"] ?? "Who is connected…"
            if clients["\(port)"] == nil { lookUpClients(port: port, server: pid) }
        case .toggleHosts:
            toolTip = nil
            NSCursor.pointingHand.set()
        }
    }

    /// Names who is on the other end of a server's connections. That means
    /// reading every process the user owns, so it runs once per hover,
    /// never on the beat.
    private func lookUpClients(port: Int, server: pid_t) {
        clients["\(port)"] = "Who is connected…"
        queue.async { [weak self] in
            var names: [String: Int] = [:]
            for pid in ProcessInspector.allProcesses() where pid != server {
                let sockets = ProcessInspector.sockets(of: pid)
                let count = sockets.filter {
                    $0.state == .established && $0.remote?.port == port && $0.remote?.isLoopback == true
                }.count
                guard count > 0, let process = ProcessInspector.process(pid) else { continue }
                names[process.name, default: 0] += count
            }
            let summary =
                names.isEmpty
                ? "Connected from outside this user's programs"
                : names.sorted { $0.value > $1.value }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
            Task { @MainActor in
                guard let self else { return }
                self.clients["\(port)"] = Untrusted.text(summary, limit: 200)
                self.toolTip = self.clients["\(port)"]
                // Asked again after a while: tabs open and close.
                try? await Task.sleep(for: .seconds(10))
                self.clients.removeValue(forKey: "\(port)")
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = rows.first(where: { $0.rect.contains(point) }) else { return }
        switch hit.action {
        case .open(let url):
            if case .open = Links.opening(url) { NSWorkspace.shared.open(url) }
        case .toggleHosts:
            showsHosts.toggle()
            needsDisplay = true
            onChange?()
        case .connections:
            break
        }
    }
}

extension TerminalView {
    /// The screen's text, for what a server printed: its URL, a port it
    /// could not take. Program text: used only to match against what the
    /// pane's own sockets confirm.
    func recentText() -> String {
        let size = session.size
        return session.withTerminal { terminal in
            (0..<size.rows).map { row in
                terminal.rowText(row: row, columns: size.columns).compactMap { cell -> String? in
                    if case .text(let value) = cell { return value }
                    return " "
                }.joined()
            }.joined(separator: "\n")
        }
    }
}
