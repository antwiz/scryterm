import CoreGraphics
import CoreText
import Foundation
import Metal
import TTYVT
import simd

/// Draws a terminal's render state with Metal.
///
/// Cell backgrounds first, then text on top, each an instanced quad draw.
/// What matters is the vertex payload -- see ``CellEffects`` -- and that
/// this renderer is ours to extend rather than a library boundary to work
/// around.
///
/// Not thread-safe. One renderer per surface, driven from one thread.
public final class TerminalRenderer {
    public struct Options: Sendable {
        /// Padding between the grid and the surface edge, in pixels.
        public var padding: Int = 8
        /// Multiplier on the recency effect; 0 disables it.
        public var glowStrength: Float = 0
        /// How fast the recency effect fades, in inverse seconds.
        public var glowDecay: Float = 12
        /// Master switch for the per-cell effect attributes.
        public var effectsEnabled: Bool = false
        /// Integer factor the grid is magnified by.
        ///
        /// At 1 the renderer draws straight into the target. Above 1 it draws
        /// the grid at its native cell size into an offscreen texture and
        /// scales that up with nearest-neighbour sampling, which is what makes
        /// pixel-art text read as pixels rather than as a blurry enlargement.
        /// Only integers, because any other factor resamples the grid.
        public var pixelScale: Int = 1

        /// Minimum contrast ratio between a cell's text and its background.
        /// 1 disables the adjustment. Terminals need this because programs
        /// happily pick unreadable color pairs.
        public var minimumContrast: Double = 1.0

        /// How each semantic role is styled. Empty means roles are read but
        /// not acted on, which is the default.
        public var roleStyles: [CellEffects.Role: RoleStyle] = [:]

        /// Selection colours. With neither set a selection inverts its
        /// cells, which stays readable whatever the program chose; setting
        /// only one keeps the cell's own value for the other.
        public var selectionBackground: SIMD4<UInt8>?
        public var selectionForeground: SIMD4<UInt8>?

        /// Find's matches, and the one Find Next is on.
        public var searchMatch = HighlightColors(
            background: SIMD4(0xFF, 0xD8, 0x66, 255), foreground: SIMD4(0x1A, 0x1A, 0x1A, 255)
        )
        public var searchSelected = HighlightColors(
            background: SIMD4(0xFF, 0x8C, 0x2E, 255), foreground: SIMD4(0x1A, 0x1A, 0x1A, 255)
        )

        public struct HighlightColors: Equatable, Sendable {
            public var background: SIMD4<UInt8>
            public var foreground: SIMD4<UInt8>
            public init(background: SIMD4<UInt8>, foreground: SIMD4<UInt8>) {
                self.background = background
                self.foreground = foreground
            }
        }

        /// The glyph colour under a block cursor. Unset means the cell's own
        /// background, which is what makes a block cursor read as inverse
        /// video rather than as a box drawn over the text.
        public var cursorText: SIMD4<UInt8>?

        /// What is painted under the grid.
        public var surface = Surface()

        /// Bursts of particles, by what sets them off. Empty means none.
        public var particles: [ParticleTrigger: ParticleEmitter] = [:]

        public init() {}

        public enum ParticleTrigger: Hashable, Sendable {
            /// A keystroke that sent input, at the cursor.
            case typing
            /// Return. Falls back to `typing` when a theme gives it nothing.
            case enter
            /// Backspace or delete. Falls back to `typing` likewise.
            case erase
            /// BEL, at the cursor.
            case bell
            /// A shell command finished with status zero (OSC 133).
            case success
            /// A shell command finished with any other status.
            case failure
            /// A pane raised an alert: a notification, or a program blocked.
            case alert
        }

        /// One kind of burst. Sizes, speeds and gravity are in cell heights,
        /// so a theme's sparks look the same on any display and at any font
        /// size, and magnify with the grid in pixel mode.
        public struct ParticleEmitter: Equatable, Sendable {
            public enum Shape: UInt32, Sendable {
                case square = 0
                case dot = 1
                /// A streak along its motion.
                case spark = 2
                /// Four points, turned at random.
                case star = 3
                /// Hollow; with growth, a shockwave.
                case ring = 4
                /// A soft disc, brightest at its centre.
                case glow = 5
            }

            /// Where a burst is born.
            public enum Origin: Sendable {
                /// The cursor's cell.
                case cursor
                /// Anywhere along the cursor's row.
                case line
            }

            /// Particles per burst.
            public var count = 0
            /// Picked from at random; empty uses the cursor colour.
            public var colors: [SIMD4<UInt8>] = []
            public var size: Float = 0.15
            /// Seconds.
            public var lifetime: Float = 0.5
            /// Cell heights per second.
            public var speed: Float = 4
            /// Degrees either side of `direction` together: 360 is every way.
            public var spread: Float = 360
            /// Degrees: 0 right, 90 down, 270 up.
            public var direction: Float = 270
            /// Cell heights per second squared; negative rises, like embers.
            public var gravity: Float = 0
            /// How much speed, size and lifetime vary between particles, 0-1.
            public var variation: Float = 0.4
            public var shape: Shape = .square
            public var origin: Origin = .cursor
            /// Per second: how fast the birth velocity bleeds away.
            public var drag: Float = 0
            /// Size change over a lifetime: -0.5 ends at half, 3 at four times.
            public var growth: Float = -0.5
            /// How much of the opacity a flicker can take, 0-1.
            public var flicker: Float = 0
            /// Cell heights either side of the path a particle sways.
            public var wobble: Float = 0
            /// Adds light to what is under it instead of covering it.
            public var additive = false
            /// Cell heights per art pixel, rounded to whole device pixels;
            /// zero draws smooth. Set, a particle is hard-edged blocks and
            /// fades by dithering.
            public var pixel: Float = 0

            public init() {}

            public var isActive: Bool { count > 0 && lifetime > 0 && size > 0 }
        }

        /// A texture and an aged edge, applied to backgrounds only -- the
        /// padding and every cell's fill -- so text is never touched.
        ///
        /// Procedural, from pixel position alone: no texture memory, and
        /// nothing that changes between frames, so it never asks the
        /// demand-driven loop for a frame of its own.
        public struct Surface: Equatable, Sendable {
            public enum Texture: UInt32, Sendable {
                case none = 0
                case paper = 1
            }

            public var texture: Texture = .none
            /// How much of the texture shows, 0-1.
            public var strength: Float = 1
            /// How far the edges darken, 0-1.
            public var vignette: Float = 0
            /// What the edges are multiplied toward.
            public var vignetteColor: SIMD4<UInt8> = SIMD4(0, 0, 0, 255)

            public init() {}

            /// An inactive surface skips its pass and changes nothing else.
            public var isActive: Bool { texture != .none || vignette > 0 }
        }

        /// A theme's instructions for one role.
        ///
        /// `tint` and `background` apply only where a program left the colour
        /// undecided: a program that chose a colour meant it, and repainting
        /// it would break every tool that colours its own output.
        public struct RoleStyle: Equatable, Sendable {
            public var tint: SIMD4<UInt8>?
            public var background: SIMD4<UInt8>?
            public var emphasis: UInt8
            public var glow: Float
            public var bold: Bool
            public var underline: Bool

            public init(
                tint: SIMD4<UInt8>? = nil,
                background: SIMD4<UInt8>? = nil,
                emphasis: UInt8 = 0,
                glow: Float = 0,
                bold: Bool = false,
                underline: Bool = false
            ) {
                self.tint = tint
                self.background = background
                self.emphasis = emphasis
                self.glow = glow
                self.bold = bold
                self.underline = underline
            }
        }
    }

    /// The atlas and pipelines, possibly shared with other renderers.
    public let resources: RenderResources
    public var options: Options { didSet { built = nil } }

    public var device: MTLDevice { resources.device }
    /// Where glyphs come from. Not necessarily a font -- see ``GlyphProvider``.
    public var glyphs: any GlyphProvider { resources.glyphs }
    public var atlas: GlyphAtlas { resources.atlas }

    /// Reused across frames; reallocated only when the grid changes size.
    private var offscreen: MTLTexture?

    /// Made by the first draw: with its lock, it cost nearly as much as the
    /// rest of a renderer on shared resources.
    private lazy var frameBuffers = FrameBufferPool()
    private var backgrounds: [CellBackground] = []
    private var textCells: [CellVertex] = []

    /// What `backgrounds` and `textCells` were built from, while a row in
    /// them may still be used again; nil builds every row.
    private var built: BuiltFrame?
    /// The frame before's text, for the next one to be written over: rows
    /// are copied out of one array into the other.
    private var spareTextCells: [CellVertex] = []

    private var recency = RecencyTracker()
    private let startTime = Date()

    /// Replaces the renderer's clock, for a test stepping through a
    /// particle's lifetime or a benchmark replaying a recording. Optional rather than a default closure: building
    /// a closure per renderer was most of what opening a pane cost.
    public var clock: (() -> Double)?

    /// Seconds since the renderer started. Particles are born and drawn on
    /// this clock.
    private func currentTime() -> Double {
        clock?() ?? Date().timeIntervalSince(startTime)
    }

    /// The most particles alive at once. A held key spawns a burst per
    /// repeat; past this the oldest go first.
    static let particleLimit = 2048
    private var particles: [ParticleVertex] = []
    /// When the last live particle dies, so "is anything animating" is a
    /// comparison rather than a scan.
    private var particlesEnd: Double = 0
    private var random = ParticleRandom(seed: 0x5EED_1E55_C0FF_EE00)
    /// Where the cursor was in the last frame built, for bursts that start
    /// there.
    /// Find's matches on screen, by viewport row, for the next frame. Set by
    /// whoever runs the search: like the cell data, they are only true of
    /// the terminal as it was when they were read.
    public var searchHighlights: [Int: [TerminalSearch.Highlight]] = [:]

    private var lastCursor: (column: Int, row: Int)?
    /// The width of the last frame built, for bursts born along a row.
    private var lastColumns = 0

    /// Scratch space for reading one cell's grapheme cluster. Reused for the
    /// whole frame rather than allocated per cell.
    private let graphemeScratch = UnsafeMutableRawBufferPointer.allocate(
        byteCount: 256, alignment: 1
    )

    /// A renderer with resources of its own.
    public convenience init(
        device: MTLDevice? = nil,
        glyphs: any GlyphProvider,
        options: Options = Options(),
        pixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        try self.init(
            resources: RenderResources(device: device, glyphs: glyphs, pixelFormat: pixelFormat),
            options: options
        )
    }

    /// A renderer drawing with resources other renderers may share. Everything
    /// per pane -- options, instance buffers, the recency history, the
    /// magnification target -- stays here.
    public init(resources: RenderResources, options: Options = Options()) throws {
        self.resources = resources
        self.options = options
    }

    /// The cell size as laid out on screen, which is the native cell size
    /// magnified by ``Options/pixelScale``.
    public var scaledCellSize: (width: Int, height: Int) {
        let scale = max(1, options.pixelScale)
        return (
            width: glyphs.metrics.cellWidth * scale,
            height: glyphs.metrics.cellHeight * scale
        )
    }

    deinit { graphemeScratch.deallocate() }

    // MARK: - Geometry

    /// Surface size in pixels needed for a grid of `columns` x `rows`.
    public func surfaceSize(columns: Int, rows: Int) -> (width: Int, height: Int) {
        let cell = scaledCellSize
        return (
            width: columns * cell.width + options.padding * 2,
            height: rows * cell.height + options.padding * 2
        )
    }

    /// The largest grid that fits in a surface of the given pixel size.
    public func gridSize(width: Int, height: Int) -> (columns: Int, rows: Int) {
        let usableWidth = max(0, width - options.padding * 2)
        let usableHeight = max(0, height - options.padding * 2)
        let cell = scaledCellSize
        return (
            columns: max(1, usableWidth / cell.width),
            rows: max(1, usableHeight / cell.height)
        )
    }

    // MARK: - Drawing

    /// Builds the frame from `state` and draws it into `target`.
    ///
    /// The caller must have completed a render-state update. Its dirty flags
    /// are cleared once the frame is built, as the renderer's to consume: a
    /// row they say is unchanged is not built again.
    /// - Parameter waitForCompletion: block until the GPU is done. Needed
    ///   only when the target is about to be read back; a presented drawable
    ///   must not stall the frame loop.
    public func draw(
        _ state: RenderState,
        into target: MTLTexture,
        drawable: MTLDrawable? = nil,
        waitForCompletion: Bool = false
    ) throws {
        // Build first, because building can exhaust the atlas and force a
        // reset-and-retry that must not span a half-issued command buffer.
        try buildFrame(state)

        let metrics = glyphs.metrics
        let scale = max(1, options.pixelScale)

        // When magnifying, the cell passes draw into an offscreen texture at
        // the glyphs' native size with no padding, and a second pass scales
        // that up into the real target. Drawing the cells large and sampling a
        // magnified atlas would just produce big blurry glyphs; the point is
        // that every source pixel really is one pixel.
        let cellTarget: MTLTexture
        if scale > 1 {
            let width = max(1, state.columns * metrics.cellWidth)
            let height = max(1, max(1, state.rows) * metrics.cellHeight)
            cellTarget = try offscreenTexture(
                width: width, height: height, pixelFormat: target.pixelFormat
            )
        } else {
            cellTarget = target
        }

        let now = currentTime()
        lastColumns = state.columns
        let uniforms = Uniforms(
            screenSize: SIMD2(Float(cellTarget.width), Float(cellTarget.height)),
            cellSize: SIMD2(Float(metrics.cellWidth), Float(metrics.cellHeight)),
            gridOrigin: scale > 1
                ? SIMD2(0, 0)
                : SIMD2(Float(options.padding), Float(options.padding)),
            atlasGrayscaleSize: SIMD2(
                Float(atlas.grayscaleSize), Float(atlas.grayscaleSize)
            ),
            atlasColorSize: SIMD2(Float(atlas.colorSize), Float(atlas.colorSize)),
            gridSize: SIMD2(UInt32(state.columns), UInt32(max(1, state.rows))),
            time: Float(now),
            glowStrength: options.glowStrength,
            glowDecay: options.glowDecay,
            effectsEnabled: options.effectsEnabled
        )

        // Out of the pool until the GPU has finished with the frame. One that
        // throws before it is committed drops them.
        let buffers = frameBuffers.take()
        try upload(into: buffers)

        guard let commandBuffer = resources.commandQueue.makeCommandBuffer() else {
            throw RendererError.noMetalDevice
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = cellTarget
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let background = built?.defaultBackground ?? defaultBackground(state)
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(background.x) / 255.0,
            green: Double(background.y) / 255.0,
            blue: Double(background.z) / 255.0,
            alpha: 1.0
        )

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noMetalDevice
        }

        var uniformsCopy = uniforms
        let uniformsLength = MemoryLayout<Uniforms>.stride

        // Magnified, this pass is the grid at native size, sitting inside the
        // padding of a target `scale` times larger.
        var surface = surfaceUniforms(
            background: background,
            origin: scale > 1 ? Float(options.padding) : 0,
            passScale: Float(scale),
            target: target
        )
        let surfaceLength = MemoryLayout<SurfaceUniforms>.stride
        if options.surface.isActive {
            try encodeSurface(&surface, encoder: encoder)
        }

        if !backgrounds.isEmpty, let backgroundBuffer = buffers.backgrounds {
            encoder.setRenderPipelineState(resources.backgroundPipeline)
            encoder.setVertexBytes(&uniformsCopy, length: uniformsLength, index: 0)
            encoder.setVertexBuffer(backgroundBuffer, offset: 0, index: 1)
            encoder.setVertexBytes(&surface, length: surfaceLength, index: 2)
            encoder.setFragmentBytes(&surface, length: surfaceLength, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: backgrounds.count
            )
        }

        if !textCells.isEmpty, let textBuffer = buffers.text {
            encoder.setRenderPipelineState(resources.textPipeline)
            encoder.setVertexBytes(&uniformsCopy, length: uniformsLength, index: 0)
            encoder.setVertexBuffer(textBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(atlas.grayscaleTexture, index: 0)
            encoder.setFragmentTexture(atlas.colorTexture, index: 1)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: textCells.count
            )
        }

        // Over the text, in the grid's own pass, so pixel mode magnifies
        // them with everything else. No particles, no pass.
        pruneParticles(now: now)
        if !particles.isEmpty {
            buffers.particles = try ensure(
                buffer: buffers.particles, holding: particles, label: "particles"
            )
            if let particleBuffer = buffers.particles {
                encoder.setRenderPipelineState(try resources.particlePipeline())
                encoder.setVertexBytes(&uniformsCopy, length: uniformsLength, index: 0)
                encoder.setVertexBuffer(particleBuffer, offset: 0, index: 1)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                    instanceCount: particles.count
                )
            }
        }

        encoder.endEncoding()

        if scale > 1 {
            try encodeUpscale(
                from: cellTarget,
                into: target,
                scale: scale,
                background: background,
                commandBuffer: commandBuffer
            )
        }

        if let drawable { commandBuffer.present(drawable) }
        commandBuffer.addCompletedHandler { [frameBuffers] _ in frameBuffers.giveBack(buffers) }
        commandBuffer.commit()
        if waitForCompletion { commandBuffer.waitUntilCompleted() }
    }

    /// Draws a frame into an offscreen texture and returns it as an image.
    ///
    /// Useful for inspecting renderer output, and the only way to see a live
    /// window's contents on a machine where screen recording is not permitted
    /// -- the app photographs itself rather than the screen photographing it.
    public func renderImage(_ state: RenderState) throws -> CGImage {
        let surface = surfaceSize(
            columns: max(1, state.columns), rows: max(1, state.rows)
        )
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: surface.width,
            height: surface.height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let target = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.textureAllocationFailed(
                size: surface.width, format: .bgra8Unorm
            )
        }

        try draw(state, into: target, waitForCompletion: true)

        let bytesPerRow = surface.width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * surface.height)
        pixels.withUnsafeMutableBytes { buffer in
            target.getBytes(
                buffer.baseAddress!,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, surface.width, surface.height),
                mipmapLevel: 0
            )
        }

        // BGRA8 premultiplied is exactly what CoreGraphics wants alongside
        // byteOrder32Little, so nothing needs shuffling.
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
            let image = CGImage(
                width: surface.width,
                height: surface.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        else { throw RendererError.bufferAllocationFailed(bytes: pixels.count) }
        return image
    }

    // MARK: - Upscaling

    /// Scales the offscreen grid into the target with nearest sampling.
    private func encodeUpscale(
        from source: MTLTexture,
        into target: MTLTexture,
        scale: Int,
        background: SIMD4<UInt8>,
        commandBuffer: MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(background.x) / 255.0,
            green: Double(background.y) / 255.0,
            blue: Double(background.z) / 255.0,
            alpha: 1.0
        )

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noMetalDevice
        }
        defer { encoder.endEncoding() }

        // The padding is surface too. The grid is blitted over the rest.
        if options.surface.isActive {
            var surface = surfaceUniforms(
                background: background, origin: 0, passScale: 1, target: target
            )
            try encodeSurface(&surface, encoder: encoder)
        }

        var uniforms = BlitUniforms(
            screenSize: SIMD2(Float(target.width), Float(target.height)),
            destinationOrigin: SIMD2(Float(options.padding), Float(options.padding)),
            destinationSize: SIMD2(
                Float(source.width * scale), Float(source.height * scale)
            ),
            sourceSize: SIMD2(Float(source.width), Float(source.height))
        )
        encoder.setRenderPipelineState(resources.blitPipeline)
        encoder.setVertexBytes(
            &uniforms, length: MemoryLayout<BlitUniforms>.stride, index: 0
        )
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(
            type: .triangleStrip, vertexStart: 0, vertexCount: 4
        )
    }

    private func surfaceUniforms(
        background: SIMD4<UInt8>,
        origin: Float,
        passScale: Float,
        target: MTLTexture
    ) -> SurfaceUniforms {
        let surface = options.surface
        func unit(_ color: SIMD4<UInt8>) -> SIMD4<Float> { SIMD4<Float>(color) / 255 }
        return SurfaceUniforms(
            base: unit(background),
            vignetteColor: unit(surface.vignetteColor),
            origin: SIMD2(repeating: origin),
            size: SIMD2(Float(target.width), Float(target.height)),
            passScale: passScale,
            grainScale: Float(max(1, options.pixelScale)),
            cellHeight: Float(glyphs.metrics.cellHeight),
            strength: surface.strength,
            vignette: surface.vignette,
            texture: surface.texture.rawValue
        )
    }

    /// Paints the surface over the whole of the current pass's target.
    private func encodeSurface(
        _ surface: inout SurfaceUniforms, encoder: MTLRenderCommandEncoder
    ) throws {
        encoder.setRenderPipelineState(try resources.surfacePipeline())
        encoder.setFragmentBytes(
            &surface, length: MemoryLayout<SurfaceUniforms>.stride, index: 0
        )
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// Returns a reusable offscreen texture of the requested size.
    private func offscreenTexture(
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat
    ) throws -> MTLTexture {
        if let existing = offscreen,
            existing.width == width,
            existing.height == height,
            existing.pixelFormat == pixelFormat
        {
            return existing
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.textureAllocationFailed(size: width, format: pixelFormat)
        }
        texture.label = "grid (pre-upscale)"
        offscreen = texture
        return texture
    }

    // MARK: - Frame building

    /// The frame last built, as far as it decides whether a row's instances
    /// are still right. The render state answers for a row's content; this is
    /// everything else a cell is made of. Options are not here: setting them
    /// forgets the frame.
    private struct BuiltFrame {
        /// The dirty flags are relative to this.
        var cleaning: RenderState.Cleaning?
        /// Instances hold places in the atlas, which another pane can reset.
        var atlasGeneration: Int
        var columns: Int
        var defaultBackground: SIMD4<UInt8>
        var defaultForeground: SIMD4<UInt8>
        var palette: [SIMD4<UInt8>]
        /// What the cursor covered, valid only at this position on a kept row.
        var cursor: (column: Int, row: Int, cell: CursorCell)?
        /// By viewport row.
        var rows: [BuiltRow?]

        func matches(_ other: BuiltFrame) -> Bool {
            cleaning != nil && cleaning === other.cleaning
                && atlasGeneration == other.atlasGeneration
                && columns == other.columns && rows.count == other.rows.count
                && defaultBackground == other.defaultBackground
                && defaultForeground == other.defaultForeground
                && palette == other.palette
        }
    }

    private struct BuiltRow {
        var id: RenderState.RowID
        var selection: ClosedRange<Int>?
        var searchMatches: [TerminalSearch.Highlight]?
        /// Its instances in `textCells`.
        var text: Range<Int>
        /// No cell in it changed recently enough to be glowing.
        var isSettled: Bool

        /// Only age changes between writes. Use the original timestamps, since
        /// adding frame intervals to a Float drifts from a freshly built row.
        mutating func advanceGlow(
            from recency: RecencyTracker, now: Double, settledAge: Float,
            row: Int, columns: Int, blank: CellBackground,
            backgrounds: inout [CellBackground], glyphs: inout [CellVertex]
        ) -> Bool {
            // A glyph's column must fit in its grid position to find its age.
            guard columns <= Int(Int16.max) + 1,
                let times = recency.changeTimes(for: id), times.count >= columns
            else { return false }

            var youngest = Float.greatestFiniteMagnitude
            let start = row * columns
            for column in 0..<columns {
                let age = RecencyTracker.age(since: times[column], now: now)
                youngest = min(youngest, age)
                let index = start + column
                // The default background loses its role as well as its age
                // at one second, just as it does when building the cell.
                if age >= 1 && backgrounds[index].color == blank.color {
                    backgrounds[index] = blank
                } else {
                    backgrounds[index].age = age
                }
            }
            // A column can have both a glyph and several decoration rules.
            for index in text {
                let column = Int(glyphs[index].gridPosition.x)
                glyphs[index].age = RecencyTracker.age(since: times[column], now: now)
            }
            isSettled = youngest >= settledAge
            return true
        }
    }

    /// The age at which a change no longer shows. The glow falls off as
    /// `exp(-age * decay)`, and at 8 it is under a tenth of a colour step; a
    /// cell of the default background carries its age for a second whatever
    /// the decay.
    private static func settledAge(_ options: Options) -> Float {
        guard options.effectsEnabled else { return 0 }
        guard options.glowStrength > 0 else { return 1 }
        return max(1, 8 / max(options.glowDecay, .leastNormalMagnitude))
    }

    /// Makes the next frame build every row, for measuring what that costs.
    public func forgetFrame() { built = nil }

    /// How many rows the last frame built rather than kept.
    public private(set) var rowsBuilt = 0

    /// The last frame's instances, for a test to compare with another's.
    var instances: (backgrounds: [CellBackground], text: [CellVertex]) { (backgrounds, textCells) }

    /// Builds a frame's instance buffers without drawing it, and reports how
    /// many instances each pass would draw.
    ///
    /// The CPU half of a frame is the part theme and effect work touches --
    /// role lookup, contrast adjustment, recency tracking -- and timing it
    /// through a full draw would bury it under command-buffer latency. This is
    /// the seam the benchmark measures it through.
    @discardableResult
    public func prepareFrame(_ state: RenderState) throws -> (backgrounds: Int, glyphs: Int) {
        try buildFrame(state)
        return (backgrounds.count, textCells.count)
    }

    /// Translates the render state into instance buffers.
    ///
    /// Retries once if the atlas fills mid-frame: reset drops every cached
    /// glyph, and the retry re-rasterizes only what this frame needs.
    private func buildFrame(_ state: RenderState) throws {
        do {
            try appendCells(state)
        } catch is GlyphAtlas.Full {
            // Usually glyphs no longer on screen fill it. When this screen's
            // alone do, it grows; past the largest, what does not fit is
            // left blank, since a frame that is never drawn freezes the pane.
            atlas.reset()
            var built = false
            while !built {
                do {
                    try appendCells(state)
                    built = true
                } catch let full as GlyphAtlas.Full {
                    guard !atlas.grow(full.kind) else { continue }
                    atlas.reset()
                    try appendCells(state, leavingOutWhatDoesNotFit: true)
                    // Its blanks are not what the rows hold.
                    self.built = nil
                    built = true
                }
            }
        }
        // Only now: a build that threw has consumed nothing.
        try state.markClean()
        built?.cleaning = state.cleaning
    }

    private func appendCells(_ state: RenderState, leavingOutWhatDoesNotFit: Bool = false) throws {
        let columns = state.columns
        let rows = max(1, state.rows)
        let colors = try state.colors()
        let defaultBackground = SIMD4<UInt8>(
            colors.background.r, colors.background.g, colors.background.b, 255
        )
        let defaultForeground = SIMD4<UInt8>(
            colors.foreground.r, colors.foreground.g, colors.foreground.b, 255
        )

        let now = currentTime()
        let metrics = glyphs.metrics
        // Everything the loop touches per cell is a local: reached through
        // `self`, each read and append is an exclusivity check and a retain,
        // and together they were a third of a plain frame.
        let options = self.options
        let effectsEnabled = options.effectsEnabled
        let styledRoles = !options.roleStyles.isEmpty
        let minimumContrast = options.minimumContrast
        var contrasted = ContrastMemo()
        var recency = RecencyTracker()
        swap(&recency, &self.recency)
        var lastTextCells: [CellVertex] = []
        swap(&lastTextCells, &self.textCells)
        var textCells: [CellVertex] = []
        swap(&textCells, &self.spareTextCells)
        textCells.removeAll(keepingCapacity: true)
        var backgrounds: [CellBackground] = []
        swap(&backgrounds, &self.backgrounds)
        defer {
            self.recency = recency
            self.textCells = textCells
            self.spareTextCells = lastTextCells
            self.backgrounds = backgrounds
        }
        recency.beginFrame()
        let palette = colors.palette.map { SIMD4<UInt8>($0.r, $0.g, $0.b, 255) }

        // Taken out first, so a build that throws leaves nothing to reuse.
        let last = built
        built = nil
        var frame = BuiltFrame(
            cleaning: state.cleaning,
            atlasGeneration: resources.atlas.generation,
            columns: columns,
            defaultBackground: defaultBackground,
            defaultForeground: defaultForeground,
            palette: palette,
            rows: Array(repeating: nil, count: rows)
        )
        let lastRows = last.flatMap { state.dirty != .full && $0.matches(frame) ? $0.rows : nil }
        let settledAge = Self.settledAge(options)
        var rowsBuilt = 0

        // The background pass indexes cells by instance id, so it needs a dense
        // grid. Text is sparse -- one instance per glyph that exists. A row
        // kept from the last frame keeps its backgrounds where they are.
        let blank = CellBackground(color: defaultBackground)
        if lastRows == nil {
            backgrounds.removeAll(keepingCapacity: true)
            backgrounds.append(contentsOf: repeatElement(blank, count: columns * rows))
        }
        /// A style's colour, or nil where the program left it undecided.
        func resolve(_ color: CellStyle.Color?) -> SIMD4<UInt8>? {
            switch color {
            case .palette(let index)?: palette[Int(index)]
            case .rgb(let rgb)?: SIMD4(rgb.r, rgb.g, rgb.b, 255)
            case nil: nil
            }
        }
        // Read once rather than through `resources` for every glyph: this is
        // the hottest loop a frame has, and a plain frame showed the chain.
        let atlas = resources.atlas

        // A block cursor is drawn opaque and its glyph redrawn on top, so the
        // glyph and background under it are captured here, while the cell is
        // visited -- the cursor is appended after the loop and cell data does
        // not outlive it. A cursor on a wide character's tail belongs to the
        // head, where the glyph is.
        let cursor = try state.cursor()
        let cursorColumn: Int
        let cursorRow: Int
        if cursor.isVisible, let column = cursor.column, let row = cursor.row {
            cursorColumn = column - (cursor.isOnWideTail ? 1 : 0)
            cursorRow = row
            lastCursor = (cursorColumn, cursorRow)
        } else {
            cursorColumn = -1
            cursorRow = -1
        }
        var under = CursorCell(background: defaultBackground)
        let covered = last?.cursor.flatMap {
            $0.column == cursorColumn && $0.row == cursorRow ? $0.cell : nil
        }

        try state.forEachRow { row in
            let viewportY = row.viewportY
            let rowKey = row.id
            let selection = row.selection
            // Once per row: with Find closed this is one lookup in an empty
            // dictionary, rather than one per cell.
            let rowMatches = searchHighlights.isEmpty ? nil : searchHighlights[viewportY]

            // Overscan rows have no slot. A cursor that moved needs a fresh
            // look at what it covers, even if the row itself is clean.
            let slot = viewportY >= 0 && viewportY < rows && rowKey.isValid ? viewportY : nil
            if let slot, let lastRows, !row.isDirty, slot != cursorRow || covered != nil,
                var kept = lastRows[slot], kept.id == rowKey,
                kept.selection == selection, kept.searchMatches == rowMatches,
                // Cursor rows used to be built every tick, so their ages
                // keep advancing even past the usual rounding threshold.
                !effectsEnabled || (kept.isSettled && slot != cursorRow)
                    || kept.advanceGlow(
                        from: recency, now: now, settledAge: settledAge, row: slot, columns: columns,
                        blank: blank, backgrounds: &backgrounds, glyphs: &lastTextCells)
            {
                if slot == cursorRow, let covered { under = covered }
                let start = textCells.count
                textCells.append(contentsOf: lastTextCells[kept.text])
                kept.text = start..<textCells.count
                frame.rows[slot] = kept
                if effectsEnabled { recency.keep(rowKey) }
                return
            }
            rowsBuilt += 1
            let textStart = textCells.count
            var youngest = Float.greatestFiniteMagnitude
            if lastRows != nil, viewportY >= 0, viewportY < rows {
                for index in viewportY * columns..<(viewportY + 1) * columns {
                    backgrounds[index] = blank
                }
            }

            try row.forEachCell { cell in
                let column = cell.column
                guard column < columns else { return }

                let isSelected = selection?.contains(column) ?? false
                let style = cell.hasStyling ? try cell.style() : nil
                let length = try cell.graphemeUTF8(into: graphemeScratch)

                // Both colours come out of the style, which is one call to
                // the library rather than one each. Only a cell with no text
                // can have a background of its own (a program erased to a
                // colour), so only those are asked.
                let ownForeground = style.flatMap { resolve($0.foreground) }
                let ownBackground =
                    length == 0
                    ? cell.backgroundColor.map { SIMD4<UInt8>($0.r, $0.g, $0.b, 255) }
                    : style.flatMap { resolve($0.background) }
                var foreground = ownForeground ?? defaultForeground
                var background = ownBackground ?? defaultBackground

                var effects = CellEffects()
                var roleGlow: Float = 0
                var forceBold = false
                var forceUnderline = false

                // Roles come from OSC 133 and OSC 8, so a theme can style a
                // prompt differently from command output without the shell
                // knowing anything about the theme.
                if styledRoles {
                    let semantics = cell.semantics()
                    let role: CellEffects.Role
                    if semantics.hyperlink {
                        role = .hyperlink
                    } else {
                        switch semantics.role {
                        case .prompt: role = .prompt
                        case .input: role = .input
                        case .output: role = .output
                        }
                    }
                    effects.role = role

                    if let style = options.roleStyles[role] {
                        effects.emphasis = style.emphasis
                        roleGlow = style.glow
                        forceBold = style.bold
                        forceUnderline = style.underline
                        // Only where the program left the colour undecided.
                        if let tint = style.tint, ownForeground == nil {
                            foreground = tint
                        }
                        if let roleBackground = style.background, ownBackground == nil {
                            background = roleBackground
                        }
                    }
                }

                // After roles, so a tint stays inside the selection's colours
                // rather than repainting selected text.
                if style?.isInverse == true { swap(&foreground, &background) }
                // Before the selection, so selecting a match shows the
                // selection: it is the more recent thing the user did.
                if let match = rowMatches?.first(where: { $0.columns.contains(column) }) {
                    let colors = match.isSelected ? options.searchSelected : options.searchMatch
                    background = colors.background
                    foreground = colors.foreground
                    // A role's glow adds light, which washes dark text out of
                    // a bright highlight.
                    roleGlow = 0
                }
                if isSelected {
                    if options.selectionBackground == nil,
                        options.selectionForeground == nil
                    {
                        swap(&foreground, &background)
                    } else {
                        background = options.selectionBackground ?? background
                        foreground = options.selectionForeground ?? foreground
                    }
                }
                if style?.isFaint == true {
                    foreground = Self.blend(foreground, toward: background, amount: 0.5)
                }
                if minimumContrast > 1 {
                    foreground = contrasted.enforce(foreground, on: background, ratio: minimumContrast)
                }

                // The fingerprint covers content and styling together.
                if effectsEnabled, rowKey.isValid {
                    effects.age = recency.age(
                        key: rowKey,
                        column: column,
                        hash: Self.fingerprint(
                            UnsafeRawBufferPointer(rebasing: graphemeScratch[0..<length]), foreground, background),
                        now: now
                    )
                    youngest = min(youngest, effects.age)
                }

                // Only viewport rows have a slot in the dense background array;
                // overscan rows are text-only until the renderer draws shifted.
                if viewportY >= 0, viewportY < rows, background != defaultBackground {
                    backgrounds[viewportY * columns + column] = CellBackground(
                        color: background, effects: effects
                    )
                } else if viewportY >= 0, viewportY < rows, effects.age < 1 {
                    backgrounds[viewportY * columns + column] = CellBackground(
                        color: defaultBackground, effects: effects
                    )
                }

                let gridPosition = SIMD2<Int16>(
                    Int16(clamping: column), Int16(clamping: viewportY)
                )
                let isCursorCell = column == cursorColumn && viewportY == cursorRow
                if isCursorCell {
                    under.background = background
                    under.wide = cell.isWide
                }

                if length > 1 || (length == 1 && graphemeScratch[0] != UInt8(ascii: " ")) {
                    var face = FontStack.Face()
                    face.bold = (style?.isBold ?? false) || forceBold
                    face.italic = style?.isItalic ?? false

                    let found: GlyphPlacement?
                    do {
                        found = try atlas.placement(
                            forUTF8: UnsafeRawBufferPointer(rebasing: graphemeScratch[0..<length]), face: face)
                    } catch is GlyphAtlas.Full where leavingOutWhatDoesNotFit {
                        found = nil
                    }
                    if let placement = found {
                        let glyph = CellVertex(
                            atlasOrigin: SIMD2(placement.atlasX, placement.atlasY),
                            atlasSize: SIMD2(placement.width, placement.height),
                            bearing: SIMD2(
                                placement.bearingX,
                                Int16(clamping: Int(placement.bearingY) + metrics.baseline)
                            ),
                            gridPosition: gridPosition,
                            color: foreground,
                            kind: placement.kind,
                            effects: effects,
                            glow: roleGlow
                        )
                        textCells.append(glyph)
                        if isCursorCell { under.glyph = glyph }
                    }
                }

                // A role can add an underline the program never asked for --
                // how a theme marks hyperlinks without the program's help.
                if forceUnderline, style?.underline == nil {
                    textCells.append(
                        Self.rule(
                            at: gridPosition,
                            top: metrics.underlinePosition,
                            thickness: metrics.underlineThickness,
                            width: metrics.cellWidth,
                            color: foreground,
                            effects: effects
                        ))
                }

                // Decorations are solid rectangles; no glyph needed.
                if let style {
                    if style.underline != nil {
                        let color = resolve(style.underlineColor) ?? foreground
                        textCells.append(
                            Self.rule(
                                at: gridPosition,
                                top: metrics.underlinePosition,
                                thickness: metrics.underlineThickness,
                                width: metrics.cellWidth,
                                color: color,
                                effects: effects
                            ))
                    }
                    if style.isStruckThrough {
                        textCells.append(
                            Self.rule(
                                at: gridPosition,
                                top: metrics.strikethroughPosition,
                                thickness: metrics.underlineThickness,
                                width: metrics.cellWidth,
                                color: foreground,
                                effects: effects
                            ))
                    }
                    if style.isOverlined {
                        textCells.append(
                            Self.rule(
                                at: gridPosition,
                                top: 0,
                                thickness: metrics.underlineThickness,
                                width: metrics.cellWidth,
                                color: foreground,
                                effects: effects
                            ))
                    }
                }
            }
            if let slot {
                frame.rows[slot] = BuiltRow(
                    id: rowKey, selection: selection, searchMatches: rowMatches,
                    text: textStart..<textCells.count, isSettled: youngest >= settledAge
                )
            }
        }
        recency.endFrame()
        if cursorRow >= 0 {
            frame.cursor = (cursorColumn, cursorRow, under)
        }
        built = frame
        self.rowsBuilt = rowsBuilt

        if cursorRow >= 0 {
            appendCursor(
                cursor,
                at: SIMD2(Int16(clamping: cursorColumn), Int16(clamping: cursorRow)),
                over: under,
                colors: colors,
                to: &textCells
            )
        }
    }

    /// What a block cursor covers, captured during the cell pass.
    private struct CursorCell {
        var background: SIMD4<UInt8>
        var glyph: CellVertex?
        var wide = false
    }

    private func appendCursor(
        _ cursor: RenderState.Cursor,
        at position: SIMD2<Int16>,
        over under: CursorCell,
        colors: RenderState.Colors,
        to textCells: inout [CellVertex]
    ) {
        let metrics = glyphs.metrics
        let tint = colors.cursor ?? colors.foreground
        let color = SIMD4<UInt8>(tint.r, tint.g, tint.b, 255)
        cursorColour = color

        switch cursor.shape {
        case .bar:
            textCells.append(
                Self.solid(
                    at: position,
                    offset: SIMD2(0, 0),
                    size: SIMD2(max(1, metrics.cellWidth / 8), metrics.cellHeight),
                    color: color
                ))
        case .underline:
            textCells.append(
                Self.rule(
                    at: position,
                    top: metrics.cellHeight - metrics.underlineThickness,
                    thickness: metrics.underlineThickness,
                    width: metrics.cellWidth,
                    color: color,
                    effects: .none
                ))
        case .blockHollow:
            // Four rules rather than a rectangle-with-hole, which the solid
            // path cannot express.
            let thickness = max(1, metrics.underlineThickness)
            for top in [0, metrics.cellHeight - thickness] {
                textCells.append(
                    Self.rule(
                        at: position, top: top, thickness: thickness,
                        width: metrics.cellWidth, color: color, effects: .none
                    ))
            }
            for left in [0, metrics.cellWidth - thickness] {
                textCells.append(
                    Self.solid(
                        at: position,
                        offset: SIMD2(left, 0),
                        size: SIMD2(thickness, metrics.cellHeight),
                        color: color
                    ))
            }
        case .block:
            // Block: opaque, with the glyph it covers drawn again on top. The
            // text pass draws in buffer order, so the copy lands over the
            // block without the cursor having to precede the text.
            textCells.append(
                Self.solid(
                    at: position,
                    offset: SIMD2(0, 0),
                    size: SIMD2(metrics.cellWidth * (under.wide ? 2 : 1), metrics.cellHeight),
                    color: color
                ))
            if var glyph = under.glyph {
                // A colour glyph ignores its tint, so an emoji survives. The
                // effects go: the block beneath carries none, and a glow or
                // emphasis on the copy alone would bleed past its edges.
                glyph.color = options.cursorText ?? under.background
                glyph.attributes = SIMD4(glyph.attributes.x, glyph.attributes.y, 0, 0)
                glyph.glow = 0
                glyph.age = CellEffects.none.age
                textCells.append(glyph)
            }
        }
    }

    // MARK: - Instance helpers

    private static func rule(
        at position: SIMD2<Int16>,
        top: Int,
        thickness: Int,
        width: Int,
        color: SIMD4<UInt8>,
        effects: CellEffects
    ) -> CellVertex {
        CellVertex(
            atlasSize: SIMD2(UInt16(clamping: width), UInt16(clamping: max(1, thickness))),
            // Bearings are measured from the cell's top-left, and a glyph's is
            // converted from its baseline-relative form when it is appended, so
            // the shader never learns about baselines. A rectangle is already
            // in cell-top terms and needs no conversion; shifting it by the
            // baseline lifts it half a row.
            bearing: SIMD2(0, Int16(clamping: top)),
            gridPosition: position,
            color: color,
            flags: CellVertex.Flags.solid,
            effects: effects
        )
    }

    private static func solid(
        at position: SIMD2<Int16>,
        offset: SIMD2<Int>,
        size: SIMD2<Int>,
        color: SIMD4<UInt8>
    ) -> CellVertex {
        CellVertex(
            atlasSize: SIMD2(UInt16(clamping: size.x), UInt16(clamping: size.y)),
            bearing: SIMD2(Int16(clamping: offset.x), Int16(clamping: offset.y)),
            gridPosition: position,
            color: color,
            flags: CellVertex.Flags.solid | CellVertex.Flags.cursor
        )
    }

    // MARK: - Color

    private func defaultBackground(_ state: RenderState) -> SIMD4<UInt8> {
        guard let colors = try? state.colors() else { return SIMD4(0, 0, 0, 255) }
        return SIMD4(colors.background.r, colors.background.g, colors.background.b, 255)
    }

    private static func blend(
        _ color: SIMD4<UInt8>,
        toward other: SIMD4<UInt8>,
        amount: Double
    ) -> SIMD4<UInt8> {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8(clamping: Int((Double(a) * (1 - amount) + Double(b) * amount).rounded()))
        }
        return SIMD4(
            mix(color.x, other.x), mix(color.y, other.y), mix(color.z, other.z), color.w
        )
    }

    /// What each 8-bit sRGB component is worth in linear light: the `pow`
    /// in the formula, done once for the only 256 values it is asked about.
    private static let linear: [Double] = (0...255).map { value in
        let normalized = Double(value) / 255.0
        return normalized <= 0.03928
            ? normalized / 12.92
            : pow((normalized + 0.055) / 1.055, 2.4)
    }

    /// Relative luminance per WCAG, on sRGB-encoded components.
    static func luminance(_ color: SIMD4<UInt8>) -> Double {
        linear.withUnsafeBufferPointer {
            0.2126 * $0[Int(color.x)] + 0.7152 * $0[Int(color.y)] + 0.0722 * $0[Int(color.z)]
        }
    }

    /// The last pair `enforceContrast` was asked about: neighbouring cells
    /// nearly always share their colours.
    private struct ContrastMemo {
        private var foreground = SIMD4<UInt8>(repeating: 0)
        private var background = SIMD4<UInt8>(repeating: 0)
        private var answer: SIMD4<UInt8>?

        mutating func enforce(
            _ foreground: SIMD4<UInt8>, on background: SIMD4<UInt8>, ratio: Double
        ) -> SIMD4<UInt8> {
            if let answer, foreground == self.foreground, background == self.background { return answer }
            let result = TerminalRenderer.enforceContrast(foreground, on: background, ratio: ratio)
            (self.foreground, self.background, answer) = (foreground, background, result)
            return result
        }
    }

    /// A cell's content and colours in 64 bits, for telling whether it
    /// changed. FNV-1a: what it must be is cheap, and a collision costs one
    /// missed glow.
    static func fingerprint(
        _ text: UnsafeRawBufferPointer, _ foreground: SIMD4<UInt8>, _ background: SIMD4<UInt8>
    ) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let colors =
            UInt64(unsafeBitCast(foreground, to: UInt32.self)) << 32
            | UInt64(unsafeBitCast(background, to: UInt32.self))
        hash = (hash ^ colors) &* 0x9e37_79b9_7f4a_7c15
        return hash ^ (hash >> 32)
    }

    static func contrast(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>) -> Double {
        let first = luminance(a)
        let second = luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// Pushes `foreground` toward black or white until it reaches `ratio`
    /// against `background`.
    ///
    /// Terminals need this because programs pick color pairs without knowing
    /// the theme -- dark grey comments on a dark background are the classic
    /// case. Moving away from the background rather than to a fixed color keeps
    /// the hue recognizable.
    static func enforceContrast(
        _ foreground: SIMD4<UInt8>,
        on background: SIMD4<UInt8>,
        ratio: Double
    ) -> SIMD4<UInt8> {
        guard contrast(foreground, background) < ratio else { return foreground }
        let target: SIMD4<UInt8> =
            luminance(background) > 0.18
            ? SIMD4(0, 0, 0, foreground.w)
            : SIMD4(255, 255, 255, foreground.w)

        var low = 0.0
        var high = 1.0
        var best = target
        // Ten steps resolves the blend to better than one part in 1000, which
        // is finer than 8-bit color can express.
        for _ in 0..<10 {
            let middle = (low + high) / 2
            let candidate = blend(foreground, toward: target, amount: middle)
            if contrast(candidate, background) >= ratio {
                best = candidate
                high = middle
            } else {
                low = middle
            }
        }
        return best
    }

    // MARK: - Buffers

    // MARK: - Particles

    /// Spawns a burst for `trigger`, at `cell` or else where the cursor was.
    /// Returns false when the theme gives the trigger no particles, so the
    /// caller knows no frame is needed.
    @discardableResult
    public func emitParticles(
        _ trigger: Options.ParticleTrigger, atCell cell: (column: Int, row: Int)? = nil
    ) -> Bool {
        guard let emitter = options.particles[trigger], emitter.isActive,
            let cell = cell ?? lastCursor
        else { return false }

        let metrics = glyphs.metrics
        let unit = Float(metrics.cellHeight)
        let cellWidth = Float(metrics.cellWidth)
        let origin = SIMD2<Float>((Float(cell.column) + 0.5) * cellWidth, (Float(cell.row) + 0.5) * unit)
        // A row spans the whole grid; without a frame yet there is no row.
        let rowWidth =
            emitter.origin == .line && lastColumns > 0
            ? Float(lastColumns) * cellWidth : 0
        // Whole device pixels, or the blocks would straddle them and blur.
        let artPixel = emitter.pixel > 0 ? max(1, (emitter.pixel * unit).rounded()) : 0
        let now = currentTime()
        let colors = emitter.colors.isEmpty ? [cursorColour] : emitter.colors
        let vary = min(max(emitter.variation, 0), 1)

        for index in 0..<emitter.count {
            let degrees = emitter.direction + (random.unit() - 0.5) * emitter.spread
            let angle = degrees * .pi / 180
            let speed = emitter.speed * unit * (1 - vary * random.unit())
            let lifetime = emitter.lifetime * (1 - vary * 0.5 * random.unit())
            var birthplace = origin
            if rowWidth > 0 { birthplace.x = random.unit() * rowWidth }
            particles.append(
                ParticleVertex(
                    origin: birthplace,
                    velocity: SIMD2(cos(angle), sin(angle)) * speed,
                    born: Float(now),
                    lifetime: lifetime,
                    size: emitter.size * unit * (1 - vary * 0.5 * random.unit()),
                    gravity: emitter.gravity * unit,
                    color: colors[(index + Int(random.unit() * Float(colors.count))) % colors.count],
                    style: emitter.shape.rawValue | (emitter.additive ? 0x100 : 0),
                    drag: max(emitter.drag, 0),
                    growth: emitter.growth,
                    flicker: min(max(emitter.flicker, 0), 1),
                    wobble: emitter.wobble * unit,
                    seed: random.unit(),
                    pixel: artPixel
                ))
            particlesEnd = max(particlesEnd, now + Double(lifetime))
        }
        if particles.count > Self.particleLimit {
            particles.removeFirst(particles.count - Self.particleLimit)
        }
        return true
    }

    /// Whether a particle is still alive, which is a reason to draw a frame.
    public var particlesAnimating: Bool { currentTime() < particlesEnd }

    /// Particles alive now.
    public var liveParticles: Int {
        pruneParticles(now: currentTime())
        return particles.count
    }

    private func pruneParticles(now: Double) {
        guard !particles.isEmpty else { return }
        let time = Float(now)
        particles.removeAll { time - $0.born > $0.lifetime }
    }

    /// The cursor colour from the last frame, for emitters with none.
    private var cursorColour = SIMD4<UInt8>(255, 255, 255, 255)

    private func upload(into buffers: FrameBuffers) throws {
        buffers.backgrounds = try ensure(
            buffer: buffers.backgrounds, holding: backgrounds, label: "cell backgrounds"
        )
        buffers.text = try ensure(
            buffer: buffers.text, holding: textCells, label: "cell glyphs"
        )
    }

    /// Reuses the existing buffer when it is large enough, and grows with
    /// headroom so a slowly widening window does not reallocate every frame.
    private func ensure<T>(
        buffer: MTLBuffer?,
        holding contents: [T],
        label: String
    ) throws -> MTLBuffer? {
        guard !contents.isEmpty else { return buffer }
        let needed = contents.count * MemoryLayout<T>.stride

        var target = buffer
        if target == nil || target!.length < needed {
            let capacity = max(needed * 2, 64 * 1024)
            guard
                let fresh = device.makeBuffer(
                    length: capacity, options: .storageModeShared
                )
            else {
                throw RendererError.bufferAllocationFailed(bytes: capacity)
            }
            fresh.label = label
            target = fresh
        }

        contents.withUnsafeBytes { source in
            target!.contents().copyMemory(
                from: source.baseAddress!, byteCount: source.count
            )
        }
        return target
    }
}
