import Foundation

/// Reads computed styles and notes every property it asks for, so a test can
/// prove the resolver consumes the whole vocabulary.
private struct Reader {
    let cascade: Cascade
    /// Only a test asks for reads; building a string per property read is
    /// a cost every theme load would otherwise pay for nothing.
    let recording: Bool
    var reads: Set<String> = []

    func style(
        _ element: String, classes: Set<String> = [], states: Set<String> = []
    ) -> ComputedStyle {
        cascade.style(for: element, classes: classes, states: states)
    }

    mutating func color(_ style: ComputedStyle, _ property: String) -> ThemeColor? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.color(property)
    }

    mutating func number(_ style: ComputedStyle, _ property: String) -> Double? {
        if recording { reads.insert("\(style.element).\(property)") }
        // Kept inside the range the property allows, which validation has
        // already told the author about: a number too large for an `Int`, or
        // for the arithmetic of a layout, would otherwise end the app.
        return style.number(property).map { ThemeVocabulary.clamp($0, element: style.element, property: property) }
    }

    mutating func string(_ style: ComputedStyle, _ property: String) -> String? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.string(property)
    }

    /// A file path, made absolute against the file that declared it, as
    /// `@import` is: a theme and its assets move together.
    mutating func path(_ style: ComputedStyle, _ property: String) -> String? {
        guard let value = string(style, property) else { return nil }
        let expanded = (value as NSString).expandingTildeInPath
        guard !expanded.hasPrefix("/"), let file = style.location(of: property)?.file,
            file.hasPrefix("/")
        else { return expanded }
        return ((file as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent(expanded)
    }

    mutating func keywords(_ style: ComputedStyle, _ property: String) -> [String]? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.keywords(property)
    }

    mutating func keyword(_ style: ComputedStyle, _ property: String) -> String? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.keyword(property)
    }

    mutating func boolean(_ style: ComputedStyle, _ property: String) -> Bool? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.boolean(property)
    }

    mutating func colors(_ style: ComputedStyle, _ property: String) -> [ThemeColor]? {
        if recording { reads.insert("\(style.element).\(property)") }
        return style.colors(property)
    }
}

extension ResolvedTheme {
    /// Resolves a cascade of stylesheets into the values consumers read.
    ///
    /// Done once per theme change. In particular, cell roles become a flat
    /// table here, so the renderer never evaluates a selector per cell per
    /// frame -- the stylesheet costs nothing on the hot path.
    public init(_ cascade: Cascade) {
        var reads = Set<String>()
        self.init(cascade, recordingReads: &reads, recording: false)
    }

    init(_ cascade: Cascade, recordingReads reads: inout Set<String>, recording: Bool = true) {
        var reader = Reader(cascade: cascade, recording: recording)
        self.init(defaultsNamed: cascade.name ?? "Untitled")
        let defaults = self

        // Terminal.
        let terminal = reader.style("terminal")
        background = reader.color(terminal, "background") ?? defaults.background
        foreground = reader.color(terminal, "color") ?? defaults.foreground
        fontFamily = reader.string(terminal, "font-family")
        fontSize = reader.number(terminal, "font-size") ?? defaults.fontSize
        padding = reader.number(terminal, "padding").map { Int($0.rounded()) } ?? defaults.padding
        minimumContrast = reader.number(terminal, "min-contrast") ?? defaults.minimumContrast
        recencyStrength = reader.number(terminal, "recency-glow") ?? 0
        recencyDecay = reader.number(terminal, "recency-decay") ?? defaults.recencyDecay
        // Derived, not declared: the switch gates the recency tracker, which
        // is the largest single cost in a themed frame, and paying it with a
        // glow of zero buys nothing.
        effectsEnabled = recencyStrength > 0

        paletteGenerate = reader.boolean(terminal, "palette-generate") ?? paletteGenerate
        if let palette = reader.colors(terminal, "palette") {
            // Padded rather than rejected: a theme that cares about the first
            // eight colours should not have to spell out the bright ones.
            var ansi = Array(palette.prefix(16))
            if ansi.count < 16 {
                ansi += Self.defaultAnsi.suffix(16 - ansi.count)
            }
            self.ansi = ansi
        }

        let scale = reader.number(terminal, "pixel-scale").map { max(1, Int($0.rounded())) }
        let threshold = reader.number(terminal, "pixel-threshold")
            .map { UInt8(clamping: Int($0.rounded())) }
        let font = reader.string(terminal, "bitmap-font")
        switch reader.keyword(terminal, "pixel-mode") {
        case "threshold":
            pixel = .threshold(value: threshold ?? 110, scale: scale ?? 2)
        case "bitmap":
            if let font {
                pixel = .bitmap(
                    path: Self.path(font, relativeTo: terminal.location(of: "bitmap-font")),
                    scale: scale ?? 2
                )
            }
        default:
            pixel = .off
        }

        // The surface under the grid.
        if let texture = reader.keyword(terminal, "texture"),
            let value = SurfaceStyle.Texture(rawValue: texture)
        {
            surface.texture = value
        }
        surface.strength =
            reader.number(terminal, "texture-strength")
            .map { min(max($0, 0), 1) } ?? surface.strength
        surface.vignette =
            reader.number(terminal, "vignette")
            .map { min(max($0, 0), 1) } ?? surface.vignette
        surface.vignetteColor = reader.color(terminal, "vignette-color")

        // Particles: one emitter per trigger, each a class on `particles`,
        // so a bare rule sets what every trigger shares.
        for trigger in ParticleTrigger.allCases {
            let style = reader.style("particles", classes: [trigger.rawValue])
            var emitter = ParticleStyle()
            emitter.count = reader.number(style, "count").map { Int($0.rounded()) } ?? 0
            emitter.colors = reader.colors(style, "color") ?? []
            emitter.size = reader.number(style, "size") ?? emitter.size
            emitter.lifetime = reader.number(style, "lifetime") ?? emitter.lifetime
            emitter.speed = reader.number(style, "speed") ?? emitter.speed
            emitter.spread = reader.number(style, "spread") ?? emitter.spread
            emitter.direction = reader.number(style, "direction") ?? emitter.direction
            emitter.gravity = reader.number(style, "gravity") ?? emitter.gravity
            emitter.variation = reader.number(style, "variation") ?? emitter.variation
            if let shape = reader.keyword(style, "shape").flatMap(ParticleStyle.Shape.init) {
                emitter.shape = shape
            }
            if let origin = reader.keyword(style, "origin").flatMap(ParticleStyle.Origin.init) {
                emitter.origin = origin
            }
            emitter.drag = reader.number(style, "drag") ?? emitter.drag
            emitter.growth = reader.number(style, "growth") ?? emitter.growth
            emitter.flicker = reader.number(style, "flicker") ?? emitter.flicker
            emitter.wobble = reader.number(style, "wobble") ?? emitter.wobble
            if let blend = reader.keyword(style, "blend").flatMap(ParticleStyle.Blend.init) {
                emitter.blend = blend
            }
            emitter.pixel = reader.number(style, "pixel") ?? emitter.pixel
            if emitter.isActive { particles[trigger] = emitter }
        }

        // Sprites: one per anchor, each a class on `sprite`, its acts the
        // moods as states. A mood that names no animation plays the bare
        // rule's, since `sprite.pane:working` matches `sprite.pane` too.
        // `sprite-scale` multiplies rather than replaces, so a theme's
        // sprites keep their sizes relative to each other as they grow.
        let spriteScale = reader.number(terminal, "sprite-scale") ?? 1
        for anchor in SpriteAnchor.allCases {
            let base = reader.style("sprite", classes: [anchor.rawValue])
            guard let source = reader.path(base, "source") else { continue }
            var sprite = SpriteStyle(source: source)
            if let position = reader.keyword(base, "position").flatMap(SpriteStyle.Position.init) {
                sprite.position = position
            }
            sprite.scale = (reader.number(base, "scale") ?? sprite.scale) * spriteScale
            sprite.particles = reader.boolean(base, "particles") ?? sprite.particles
            sprite.inset = reader.number(base, "inset") ?? sprite.inset
            if let track = reader.keyword(base, "track").flatMap(SpriteStyle.Track.init) {
                sprite.track = track
            }
            sprite.speed = reader.number(base, "speed") ?? sprite.speed
            sprite.opacity = reader.number(base, "opacity") ?? sprite.opacity
            for mood in SpriteMood.allCases {
                let style = reader.style("sprite", classes: [anchor.rawValue], states: [mood.rawValue])
                let name = reader.string(style, "animation") ?? reader.keyword(style, "animation")
                sprite.acts[mood] = SpriteStyle.Act(
                    animation: name == "none" ? nil : name,
                    loop: reader.boolean(style, "loop") ?? false,
                    rest: reader.number(style, "rest") ?? 0
                )
            }
            sprites[anchor] = sprite
        }

        for anchor in OrnamentAnchor.allCases {
            let style = reader.style("ornament", classes: [anchor.rawValue])
            guard let source = reader.path(style, "source") else { continue }
            var ornament = OrnamentStyle(source: source)
            ornament.scale = reader.number(style, "scale") ?? ornament.scale
            ornament.opacity = reader.number(style, "opacity") ?? ornament.opacity
            ornament.inset = reader.number(style, "inset") ?? ornament.inset
            ornaments[anchor] = ornament
        }

        icons = reader.path(reader.style("icons"), "source")

        let bubbleStyle = reader.style("bubble")
        bubble.background = reader.color(bubbleStyle, "background") ?? bubble.background
        bubble.color = reader.color(bubbleStyle, "color") ?? bubble.color
        bubble.borderColor = reader.color(bubbleStyle, "border-color") ?? bubble.borderColor
        bubble.fontFamily = reader.string(bubbleStyle, "font-family")
        bubble.fontSize = reader.number(bubbleStyle, "font-size") ?? bubble.fontSize
        bubble.pixel = reader.number(bubbleStyle, "pixel").map { Int($0.rounded()) } ?? bubble.pixel
        bubble.duration = reader.number(bubbleStyle, "duration") ?? bubble.duration
        bubble.maxWidth = reader.number(bubbleStyle, "max-width") ?? bubble.maxWidth

        // Cursor and selection.
        let cursorStyle = reader.style("cursor")
        cursor = reader.color(cursorStyle, "background")
        cursorText = reader.color(cursorStyle, "color")

        let selection = reader.style("selection")
        selectionBackground = reader.color(selection, "background")
        selectionForeground = reader.color(selection, "color")

        let match = reader.style("search")
        let current = reader.style("search", states: ["selected"])
        search.matchBackground = reader.color(match, "background") ?? search.matchBackground
        search.matchForeground = reader.color(match, "color") ?? search.matchForeground
        search.selectedBackground = reader.color(current, "background") ?? search.selectedBackground
        search.selectedForeground = reader.color(current, "color") ?? search.selectedForeground

        // Cell roles, resolved once into the table the renderer reads.
        var roles: [CellRole: RoleStyle] = [:]
        for role in CellRole.allCases {
            let style = reader.style("cell", classes: [role.rawValue])
            let tint = reader.color(style, "color")
            let fill = reader.color(style, "background")
            let weight = reader.keyword(style, "font-weight")
            let decoration = reader.keyword(style, "text-decoration")
            let glow = reader.number(style, "glow")
            let emphasis = reader.number(style, "emphasis")

            // An unstyled role is absent rather than empty, so the renderer
            // can skip looking it up.
            guard
                tint != nil || fill != nil || weight != nil || decoration != nil
                    || glow != nil || emphasis != nil
            else { continue }

            roles[role] = RoleStyle(
                tint: tint,
                background: fill,
                emphasis: UInt8(clamping: Int((emphasis ?? 0).rounded())),
                glow: glow ?? 0,
                // Tri-state: `normal` and `none` must be distinguishable from
                // "said nothing", so a later sheet can turn them off.
                bold: weight.map { $0 == "bold" },
                underline: decoration.map { $0 == "underline" }
            )
        }
        self.roles = roles

        // Panes.
        let pane = reader.style("pane")
        let focused = reader.style("pane", states: ["focused"])
        unfocusedDim = 1 - min(max(reader.number(pane, "opacity") ?? 1, 0), 1)
        focusedDim = 1 - min(max(reader.number(focused, "opacity") ?? 1, 0), 1)
        // Only the focused pane draws a border, so that is where it is read;
        // a bare `pane { border-color }` reaches it through the cascade.
        focusBorderColor = reader.color(focused, "border-color")
        let attentionPane = reader.style("pane", states: ["attention"])
        attentionBorderColor =
            reader.color(attentionPane, "border-color")
            ?? defaults.attentionBorderColor
        attentionBorderWidth =
            reader.number(attentionPane, "border-width")
            ?? defaults.attentionBorderWidth
        focusBorderWidth = reader.number(focused, "border-width") ?? defaults.focusBorderWidth

        let divider = reader.style("divider")
        dividerColor = reader.color(divider, "background")
        dividerThickness =
            reader.number(divider, "thickness")
            .map { max(0, Int($0.rounded())) } ?? defaults.dividerThickness

        // Tabs. `tab:active` matches `tab` too, so an active tab inherits
        // whatever it does not override.
        let bar = reader.style("tabbar")
        let tab = reader.style("tab")
        let active = reader.style("tab", states: ["active"])
        var tabs = defaults.tabs

        if let position = reader.keyword(bar, "position"),
            let value = TabBarStyle.Position(rawValue: position)
        {
            tabs.position = value
        }
        tabs.size = reader.number(bar, "size").map { Int($0.rounded()) } ?? tabs.size
        tabs.tabSize = reader.number(bar, "tab-size").map { Int($0.rounded()) } ?? tabs.tabSize
        tabs.gap = reader.number(bar, "gap").map { Int($0.rounded()) } ?? tabs.gap
        tabs.barPadding = reader.number(bar, "padding").map { Int($0.rounded()) } ?? tabs.barPadding
        tabs.background = reader.color(bar, "background")
        tabs.borderColor = reader.color(bar, "border-color")
        tabs.showWithSingleTab = reader.boolean(bar, "show-single") ?? tabs.showWithSingleTab

        tabs.inactiveBackground = reader.color(tab, "background")
        tabs.inactiveForeground = reader.color(tab, "color")
        tabs.padding = reader.number(tab, "padding").map { Int($0.rounded()) } ?? tabs.padding
        tabs.fontSize = reader.number(tab, "font-size") ?? tabs.fontSize
        tabs.cornerRadius = reader.number(tab, "radius").map { Int($0.rounded()) } ?? tabs.cornerRadius
        tabs.maxTitleLength =
            reader.number(tab, "max-title-length")
            .map { Int($0.rounded()) } ?? tabs.maxTitleLength

        tabs.activeBackground = reader.color(active, "background")
        tabs.activeForeground = reader.color(active, "color")
        // The indicator only ever marks the active tab.
        if let indicator = reader.keyword(active, "indicator"),
            let value = TabBarStyle.Indicator(rawValue: indicator)
        {
            tabs.indicator = value
        }
        tabs.indicatorColor = reader.color(active, "indicator-color")
        tabs.indicatorThickness =
            reader.number(active, "indicator-thickness")
            .map { Int($0.rounded()) } ?? tabs.indicatorThickness

        tabs.indicatorInset = reader.number(active, "indicator-inset") ?? tabs.indicatorInset
        tabs.indicatorGlow = reader.number(active, "indicator-glow")
        tabs.indicatorGlowColor = reader.color(active, "indicator-glow-color")
        tabs.indicatorGlowOpacity =
            reader.number(active, "indicator-glow-opacity")
            ?? tabs.indicatorGlowOpacity
        tabs.borderWidth = reader.number(bar, "border-width") ?? tabs.borderWidth
        tabs.pixel = reader.number(bar, "pixel").map { Int($0.rounded()) } ?? tabs.pixel
        tabs.pixelText = reader.boolean(bar, "pixel-text") ?? tabs.pixelText
        tabs.pixelMarks = reader.keyword(bar, "marks").map { $0 == "pixel" } ?? tabs.pixelMarks
        let lines = (reader.keywords(tab, "lines") ?? []).compactMap(TabLine.init)
        tabs.lines = lines.isEmpty ? tabs.lines : lines
        tabs.lineSpacing = reader.number(tab, "line-spacing") ?? tabs.lineSpacing
        // Styles only for the lines the bar shows: each is two cascade
        // queries, and a line nobody draws has no use for one. The
        // directory's is always read: a tab's folder and the rows under it
        // are drawn in it.
        let styled = tabs.lines.contains(.directory) ? tabs.lines : tabs.lines + [.directory]
        for line in styled where line != .title {
            let style = reader.style("tab-detail", classes: [line.rawValue])
            let active = reader.style("tab-detail", classes: [line.rawValue], states: ["active"])
            let detail = TabDetailStyle(
                color: reader.color(style, "color"),
                activeColor: reader.color(active, "color"),
                fontSize: reader.number(style, "font-size"),
                fontFamily: reader.string(style, "font-family"),
                bold: reader.keyword(style, "font-weight") == "bold",
                banner: reader.keyword(style, "banner").flatMap(TabDetailStyle.Banner.init) ?? .none,
                background: reader.color(style, "background"),
                activeBackground: reader.color(active, "background"),
                borderColor: reader.color(style, "border-color"),
                activeBorderColor: reader.color(active, "border-color"),
                glow: reader.number(style, "glow"),
                icon: reader.boolean(style, "icon") ?? false
            )
            // Only what a theme said: a missing entry already means "follow
            // the title", and an empty theme must equal the defaults.
            if detail != TabDetailStyle() { tabs.details[line] = detail }
        }
        tabs.fontFamily = reader.string(tab, "font-family")
        tabs.bold = reader.keyword(tab, "font-weight") == "bold"
        tabs.activeBold = reader.keyword(active, "font-weight") == "bold"

        // `tab:attention` matches `tab` too, so a state that says nothing
        // about its colours keeps the plain tab's: the badge alone carries
        // the news.
        for (state, path) in [
            ("attention", \TabBarStyle.attention),
            ("finished", \TabBarStyle.finished),
            ("activity", \TabBarStyle.activity),
        ] {
            let style = reader.style("tab", states: [state])
            tabs[keyPath: path] = TabColors(
                background: reader.color(style, "background"),
                foreground: reader.color(style, "color")
            )
        }

        // Each state starts from its own default and takes what the theme
        // says; a bare `badge` or `progress` rule reaches every state.
        for (state, path) in [
            ("attention", \BadgeStyles.attention),
            ("finished", \BadgeStyles.finished),
            ("activity", \BadgeStyles.activity),
        ] {
            let style = reader.style("badge", states: [state])
            var badge = tabs.badges[keyPath: path]
            if let shape = reader.keyword(style, "shape").flatMap(BadgeStyle.Shape.init) {
                badge.shape = shape
            }
            badge.size = reader.number(style, "size") ?? badge.size
            badge.color = reader.color(style, "color") ?? badge.color
            badge.borderWidth = reader.number(style, "border-width") ?? badge.borderWidth
            badge.glow = reader.number(style, "glow") ?? badge.glow
            if let position = reader.keyword(style, "position")
                .flatMap(BadgeStyle.Position.init)
            {
                badge.position = position
            }
            tabs.badges[keyPath: path] = badge
        }

        for (states, path) in [
            ([String](), \ProgressStyles.normal),
            (["failed"], \ProgressStyles.failed),
            (["paused"], \ProgressStyles.paused),
            (["indeterminate"], \ProgressStyles.indeterminate),
        ] {
            let style = reader.style("progress", states: Set(states))
            var progress = tabs.progress[keyPath: path]
            progress.color = reader.color(style, "color") ?? progress.color
            progress.background = reader.color(style, "background") ?? progress.background
            progress.thickness = reader.number(style, "thickness") ?? progress.thickness
            progress.opacity = reader.number(style, "opacity") ?? progress.opacity
            tabs.progress[keyPath: path] = progress
        }
        self.tabs = tabs

        reads = reader.reads
    }

    /// A path in a theme is relative to the file that wrote it, so a theme and
    /// its bitmap font can travel together.
    private static func path(_ path: String, relativeTo location: SourceLocation?) -> String {
        guard !path.hasPrefix("/"), let file = location?.file else { return path }
        let directory = (file as NSString).deletingLastPathComponent
        return ((directory as NSString).appendingPathComponent(path) as NSString)
            .standardizingPath
    }
}
