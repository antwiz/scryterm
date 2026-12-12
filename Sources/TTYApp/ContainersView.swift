import AppKit
import TTYAttention
import TTYIntegrations
import TTYTheme

/// The Containers section: the engine's containers grouped by Compose
/// project -- this repository's first -- and its images, kept current by
/// the engine's own event stream rather than by polling.
///
/// Logs and shells are typed into a split, so it is plain what ran; stop,
/// restart and remove go through the engine's API, confirmed first.
@MainActor
final class ContainersView: NSView, PanelBody {
    var view: NSView { self }
    let title = "Containers"
    var onChange: (() -> Void)?
    var onRunCommand: ((_ command: String, _ directory: String) -> Void)?

    private(set) var snapshot: DockerSnapshot?
    /// When each container last changed state, for its burst.
    private var recency = Recency<String, String>()
    private var burstTimer: Timer?
    private var repository: String?
    private var theme: ResolvedTheme?
    /// The theme's own drawings, for the parts it redraws.
    private var icons: ThemeIcons?
    private var monitor: Task<Void, Never>?
    private var rows: [(rect: CGRect, container: DockerContainer?, url: URL?)] = []
    private var imagesRect: CGRect?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    // MARK: - PanelBody

    var badge: String? { snapshot.map { $0.engine.name } }
    var hasContent: Bool { !(snapshot?.containers.isEmpty ?? true) }

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive, isEnabled { start() } else { stop() }
        }
    }
    /// The `containers` setting. Off, no engine is asked.
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                stop()
                receive(nil)
            } else if isActive {
                start()
            }
        }
    }
    var isExpanded = false

    var mark: SectionMark {
        guard let snapshot else { return .none }
        let shown = shownContainers(snapshot)
        let failing = shown.contains(where: \.isFailing)
        let starting = shown.contains { $0.health == .starting }
        let running = snapshot.containers.filter { $0.state == .running }.count
        return SectionMark(
            state: failing ? .failed : starting ? .working : .idle, label: running > 0 ? "\(running)" : nil)
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        icons = ThemeIcons(theme.icons)
        needsDisplay = true
    }

    func follow(directory: String?, repository: String?) {
        let root = repository.map { ($0 as NSString).standardizingPath }
        guard root != self.repository else { return }
        self.repository = root
        needsDisplay = true
        onChange?()
    }

    /// The container publishing a port on this machine, for the Running
    /// section's connections.
    func container(publishing port: Int) -> String? {
        snapshot?.containers.first { $0.state == .running && $0.ports.contains { $0.host == port } }
            .map { $0.service ?? $0.name }
    }

    // MARK: - The engine

    /// Finds the engine, reads it, and follows its events; when it is not
    /// running, tries again on a backoff, so starting Docker Desktop
    /// brings the section back without a click.
    private func start() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            var failures = 0
            // The loop holds its view only weakly, and ends with it: a
            // closed window must not leave it knocking on the socket.
            while !Task.isCancelled, self != nil {
                guard let engine = DockerEngine.locate() else {
                    self?.receive(nil)
                    failures += 1
                    try? await Task.sleep(for: .seconds(min(60, 5 * failures)))
                    continue
                }
                do {
                    let client = try await DockerClient.connect(engine)
                    failures = 0
                    self?.receive(try await client.snapshot())
                    // Every event is a cue to read again; a burst of them
                    // -- `compose up` -- is one read, a moment later.
                    var due: Task<Void, Never>?
                    for try await _ in client.events() {
                        guard self != nil else { break }
                        due?.cancel()
                        due = Task {
                            try? await Task.sleep(for: .milliseconds(300))
                            guard !Task.isCancelled, let snapshot = try? await client.snapshot() else { return }
                            self?.receive(snapshot)
                        }
                    }
                } catch {
                    self?.receive(nil)
                }
                failures += 1
                try? await Task.sleep(for: .seconds(min(60, 5 * failures)))
            }
        }
    }

    private func stop() {
        monitor?.cancel()
        monitor = nil
        burstTimer?.invalidate()
        burstTimer = nil
    }

    /// Ticks while a burst plays, and only then.
    private func animate() {
        guard burstTimer == nil, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsDisplay = true
                if (self.recency.glowEnds(fade: Self.burst) ?? .distantPast) <= Date() {
                    self.burstTimer?.invalidate()
                    self.burstTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        burstTimer = timer
    }

    private func receive(_ snapshot: DockerSnapshot?) {
        guard snapshot != self.snapshot else { return }
        self.snapshot = snapshot
        var states: [String: String] = [:]
        for container in snapshot?.containers ?? [] {
            states[container.id] =
                container.state.rawValue + "/" + (container.health?.rawValue ?? "") + "/"
                + container.status
                .prefix(12)
        }
        if !recency.update(states, at: Date()).isEmpty { animate() }
        needsDisplay = true
        onChange?()
    }

    // MARK: - Grouping

    /// Every container of a Compose project, and of the rest only those
    /// running or in trouble: a stopped container from last month is not
    /// news.
    private func shownContainers(_ snapshot: DockerSnapshot) -> [DockerContainer] {
        snapshot.containers.filter { $0.project != nil || $0.state == .running || $0.isFailing }
    }

    private func groups(_ snapshot: DockerSnapshot) -> [(title: String, containers: [DockerContainer])] {
        let shown = shownContainers(snapshot)
        var projects: [String: [DockerContainer]] = [:]
        var loose: [DockerContainer] = []
        for container in shown {
            if let project = container.project {
                projects[project, default: []].append(container)
            } else {
                loose.append(container)
            }
        }
        func isHere(_ containers: [DockerContainer]) -> Bool {
            guard let repository, let folder = containers.first?.workingDirectory else { return false }
            let place = (folder as NSString).standardizingPath
            return place == repository || place.hasPrefix(repository + "/")
        }
        var result = projects.map { name, containers in
            (
                title: name + (isHere(containers) ? " · this repository" : ""), containers: containers,
                here: isHere(containers)
            )
        }
        result.sort { ($0.here ? 0 : 1, $0.title) < ($1.here ? 0 : 1, $1.title) }
        var ordered = result.map { (title: $0.title, containers: $0.containers.sorted { $0.name < $1.name }) }
        if !loose.isEmpty {
            ordered.append((title: "Other containers", containers: loose.sorted { $0.name < $1.name }))
        }
        return ordered
    }

    // MARK: - Drawing

    private let pad: CGFloat = 14
    private let rowHeight: CGFloat = 30

    // MARK: - The box

    /// One art pixel: 1.5 points, three device pixels on a Retina display.
    private var artPixel: CGFloat { PixelArt.pixel(1.5, scale: window?.backingScaleFactor ?? 2) }
    private var boxWidth: CGFloat {
        PixelArt.size(of: icons?.rows(.container) ?? PixelArt.crate, pixel: artPixel).width
    }

    /// A container as a shipping box: blue while it runs, half stacked
    /// while it starts, red while it fails, grey once stopped. A change
    /// of state throws a few blue pixels off its lid; a box that is
    /// restarting shakes as each restart lands. At rest it is still.
    private func drawBox(_ container: DockerContainer, in rect: CGRect) {
        let pixel = artPixel
        let starting = container.health == .starting || container.state == .created
        let part: IconPart =
            container.isFailing
            ? .containerFailed
            : starting ? .containerStarting : container.state == .running ? .container : .containerStopped
        let themed = icons?.rows(part)
        let size = PixelArt.size(of: themed ?? PixelArt.crate, pixel: pixel)
        var origin = CGPoint(x: rect.minX, y: (rect.midY - size.height / 2).rounded())
        let age = 1 - recency.glow(of: container.id, at: Date(), fade: Self.burst)
        let changed = age < 1
        if container.isFailing, changed {
            // Three steps of shake, whole art pixels, as pixel art moves.
            origin.x += [0, -pixel, pixel, 0][Int(age * 12) % 4]
        }
        let ramp: PixelArt.Ramp =
            container.isFailing ? .red : container.state == .running || starting ? .blue : .grey
        var sparks = PixelArt.crateColours(.blue)
        if let icons, let themed {
            var colours = icons.colours(part, roles: [:])
            // A sheet that drew only the running container says the other
            // states the way the built-in grey does: faded. Failing still
            // shakes, below.
            if !icons.drawsOwn(part), part == .containerStopped || part == .containerStarting {
                colours = colours.mapValues { $0.withAlphaComponent(0.45) }
            }
            PixelArt.draw(themed, colours: colours, at: origin, pixel: pixel)
            sparks = ["d": palette.accent, "f": palette.ink]
        } else {
            PixelArt.draw(
                starting ? PixelArt.crateStarting : PixelArt.crate, colours: PixelArt.crateColours(ramp), at: origin,
                pixel: pixel)
        }
        guard changed, ramp == .blue else { return }
        // A few pixels rising off the lid, each from its own column.
        let colours = sparks
        let width = (themed ?? PixelArt.crate).map(\.count).max() ?? 16
        for (index, column) in [width / 5, width / 2, width * 3 / 4].enumerated() {
            let t = age - CGFloat(index) * 0.12
            guard t > 0, t < 0.85 else { continue }
            let rise = (t * 26 / pixel).rounded() * pixel
            let drift = CGFloat([-1, 0, 1][index]) * (t * 6 / pixel).rounded() * pixel
            (index == 1 ? colours["f"]! : colours["d"]!).withAlphaComponent(1 - t).setFill()
            CGRect(
                x: origin.x + CGFloat(column) * pixel + drift, y: origin.y - pixel - rise, width: pixel * 1.5,
                height: pixel * 1.5
            ).fill()
        }
    }

    /// How long a change of state animates.
    private static let burst: TimeInterval = 2.5

    var preferredHeight: CGFloat {
        guard let snapshot else { return 0 }
        let groups = groups(snapshot)
        return 8 + CGFloat(groups.count) * 20 + CGFloat(groups.reduce(0) { $0 + $1.containers.count }) * (rowHeight + 2)
            + (snapshot.images != nil ? 24 : 0) + 6
    }

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }

    override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        rows = []
        imagesRect = nil
        guard let snapshot else { return }
        var y: CGFloat = 6
        for group in groups(snapshot) {
            text(Untrusted.text(group.title, limit: 60), at: CGPoint(x: pad, y: y + 2), size: 11, colour: p.ink(0.45))
            y += 20
            for container in group.containers {
                drawRow(container, at: y, p)
                y += rowHeight + 2
            }
        }
        if let images = snapshot.images {
            let rect = CGRect(x: pad, y: y + 4, width: bounds.width - pad * 2, height: 18)
            imagesRect = rect
            var line =
                "Images · \(images.count) · "
                + ByteCountFormatter.string(fromByteCount: images.bytes, countStyle: .file)
            if images.dangling > 0 {
                line +=
                    ", " + ByteCountFormatter.string(fromByteCount: images.danglingBytes, countStyle: .file)
                    + " dangling"
            }
            text(line, at: CGPoint(x: pad, y: rect.minY + 1), size: 11, colour: p.ink(0.45))
        }
    }

    private func drawRow(_ container: DockerContainer, at y: CGFloat, _ p: ChangesView.Palette) {
        let rect = CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: rowHeight)
        if container.isFailing {
            p.removed.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: 0), xRadius: 5, yRadius: 5).fill()
        }
        drawBox(container, in: rect)
        var x = rect.minX + boxWidth + 10
        x +=
            text(
                Untrusted.text(container.service ?? container.name, limit: 40), at: CGPoint(x: x, y: rect.minY + 7),
                size: 12,
                colour: p.ink(container.state == .running ? 0.88 : 0.55)) + 8
        let detail: String
        if container.isFailing {
            detail =
                container.state == .restarting ? "restarting" : container.health == .unhealthy ? "unhealthy" : "dead"
        } else if container.state == .exited {
            detail = "exited" + (container.exitCode.map { " \($0)" } ?? "")
        } else {
            detail = Untrusted.text(
                container.image.split(separator: "/").last.map(String.init) ?? container.image, limit: 30)
        }
        x +=
            text(
                detail, at: CGPoint(x: x, y: rect.minY + 8), size: 10.5,
                colour: container.isFailing ? p.removed : p.ink(0.42)) + 8
        var right = rect.maxX
        for port in container.ports.prefix(2).reversed() where container.state == .running {
            let label = ":\(port.host)"
            let width = textWidth(label, size: 11)
            text(label, at: CGPoint(x: right - width, y: rect.minY + 8), size: 11, colour: p.accent, mono: true)
            right -= width + 8
        }
        rows.append((rect.insetBy(dx: -6, dy: 0), container, nil))
    }

    @discardableResult
    private func text(
        _ string: String, at point: CGPoint, size: CGFloat, colour: NSColor, mono: Bool = false
    ) -> CGFloat {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour])
        let width = min(ceil(attributed.size().width), max(0, bounds.width - point.x - pad))
        attributed.draw(
            with: CGRect(x: point.x, y: point.y, width: width, height: ceil(attributed.size().height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return width
    }

    private func textWidth(_ string: String, size: CGFloat) -> CGFloat {
        ceil(
            NSAttributedString(
                string: string, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular)]
            ).size().width)
    }

    // MARK: - Mouse and actions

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
        if let container = rows.first(where: { $0.rect.contains(point) })?.container {
            toolTip = Untrusted.text("\(container.name) · \(container.image) · \(container.status)", limit: 200)
        } else {
            toolTip = nil
        }
    }

    /// A click on a row shows its logs, which is what a container row is
    /// usually opened for; the rest is in its context menu.
    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 1,
            let container = rows.first(where: { $0.rect.contains(convert(event.locationInWindow, from: nil)) })?
                .container
        else { return }
        logs(container)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        if imagesRect?.contains(point) == true, let images = snapshot?.images, images.dangling > 0 {
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem("Remove Dangling Images…") { [weak self] in self?.pruneImages() })
            return menu
        }
        guard let container = rows.first(where: { $0.rect.contains(point) })?.container else { return nil }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Show Logs") { [weak self] in self?.logs(container) })
        if container.state == .running {
            menu.addItem(ClosureMenuItem("Open a Shell") { [weak self] in self?.shell(container) })
            for port in container.ports {
                guard let url = URL(string: "http://localhost:\(port.host)/") else { continue }
                menu.addItem(
                    ClosureMenuItem("Open localhost:\(port.host)") {
                        if case .open = Links.opening(url) { NSWorkspace.shared.open(url) }
                    })
            }
        }
        menu.addItem(.separator())
        if container.state == .running || container.state == .restarting {
            menu.addItem(ClosureMenuItem("Restart…") { [weak self] in self?.confirm("restart", container) })
            menu.addItem(ClosureMenuItem("Stop…") { [weak self] in self?.confirm("stop", container) })
        } else {
            menu.addItem(ClosureMenuItem("Start") { [weak self] in self?.perform("start", container) })
        }
        let remove = ClosureMenuItem("Remove…") { [weak self] in self?.confirm("remove", container) }
        // Removing a container that holds a named volume is more than a
        // container; that one is the user's to do on the command line.
        remove.isEnabled = !container.hasVolumes && container.state != .running
        if container.hasVolumes { remove.toolTip = "It holds a named volume" }
        menu.autoenablesItems = false
        menu.addItem(remove)
        return menu
    }

    /// A container name is untrusted text from the engine: only a name
    /// Docker itself would accept is typed into a shell.
    private func safeName(_ container: DockerContainer) -> String? {
        let name = container.name
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first),
            name.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || "_.-".unicodeScalars.contains($0)
            }),
            name.allSatisfy(\.isASCII)
        else { return nil }
        return name
    }

    private var directory: String { repository ?? NSHomeDirectory() }

    private func logs(_ container: DockerContainer) {
        guard let name = safeName(container), let command = snapshot?.engine.command else { return }
        onRunCommand?("\(command) logs -f --tail 200 \(name)", directory)
    }

    private func shell(_ container: DockerContainer) {
        guard let name = safeName(container), let command = snapshot?.engine.command else { return }
        onRunCommand?("\(command) exec -it \(name) sh", directory)
    }

    private func confirm(_ action: String, _ container: DockerContainer) {
        guard let window else { return }
        let alert = NSAlert()
        let name = Untrusted.text(container.service ?? container.name, limit: 60)
        alert.messageText = "\(action.capitalized) \(name)?"
        alert.informativeText =
            action == "remove"
            ? "The container is deleted. Its image stays."
            : "\(name) is \(action == "stop" ? "stopped" : "restarted") now."
        alert.addButton(withTitle: action.capitalized)
        alert.addButton(withTitle: "Cancel")
        if action == "remove" { alert.alertStyle = .warning }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.perform(action, container) }
        }
    }

    private func perform(_ action: String, _ container: DockerContainer) {
        guard let engine = snapshot?.engine else { return }
        Task {
            guard let client = try? await DockerClient.connect(engine) else { return }
            try? await client.perform(action, on: container.id)
        }
    }

    private func pruneImages() {
        guard let window, let snapshot, let images = snapshot.images else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(images.dangling) dangling images?"
        alert.informativeText =
            "Untagged images nothing uses. This frees "
            + ByteCountFormatter.string(fromByteCount: images.danglingBytes, countStyle: .file) + "."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task {
                guard let client = try? await DockerClient.connect(snapshot.engine) else { return }
                try? await client.pruneDanglingImages()
            }
        }
    }
}
