import Metal

/// The part of a renderer that depends only on the glyphs and the device: the
/// glyph atlas, the compiled pipelines and the command queue.
///
/// Panes drawing with the same typography share one. An atlas is 8 MiB of
/// texture and nothing in it belongs to a pane -- every pane rasterizes the
/// same glyphs -- so eight splits each holding their own spent 56 MiB on
/// copies, and compiled the shaders eight times.
///
/// Sharing is safe because every draw rebuilds its instance buffers first. A
/// renderer whose glyphs another evicted on a full atlas re-rasterizes them on
/// its next frame; nothing ever draws placements from an earlier one. It is
/// not thread-safe: renderers sharing resources must draw from one thread, as
/// panes do from the main thread.
public final class RenderResources {
    public let device: MTLDevice
    /// Where glyphs come from. Not necessarily a font -- see ``GlyphProvider``.
    public let glyphs: any GlyphProvider
    public let atlas: GlyphAtlas
    public let pixelFormat: MTLPixelFormat

    let commandQueue: MTLCommandQueue
    let backgroundPipeline: MTLRenderPipelineState
    let textPipeline: MTLRenderPipelineState
    let blitPipeline: MTLRenderPipelineState

    /// Built on first use: most themes never draw a surface, and a pipeline
    /// compile is a fifth of what creating resources costs.
    func surfacePipeline() throws -> MTLRenderPipelineState {
        if let built = surface { return built }
        let built = try Self.pipeline(
            device: device,
            library: library,
            vertex: "surface_vertex",
            fragment: "surface_fragment",
            pixelFormat: pixelFormat
        )
        surface = built
        return built
    }

    /// Built on first use, like the surface: a theme without particles never
    /// pays for compiling it.
    func particlePipeline() throws -> MTLRenderPipelineState {
        if let built = particle { return built }
        let built = try Self.pipeline(
            device: device,
            library: library,
            vertex: "particle_vertex",
            fragment: "particle_fragment",
            pixelFormat: pixelFormat,
            premultiplied: true
        )
        particle = built
        return built
    }

    private let library: MTLLibrary
    private var surface: MTLRenderPipelineState?
    private var particle: MTLRenderPipelineState?

    public init(
        device: MTLDevice? = nil,
        glyphs: any GlyphProvider,
        pixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else {
            throw RendererError.noMetalDevice
        }
        self.device = device
        self.glyphs = glyphs
        self.pixelFormat = pixelFormat
        self.atlas = try GlyphAtlas(provider: glyphs, device: device)

        guard let commandQueue = device.makeCommandQueue() else {
            throw RendererError.noMetalDevice
        }
        self.commandQueue = commandQueue

        do {
            library = try device.makeLibrary(source: Shaders.source, options: nil)
        } catch {
            throw RendererError.shaderCompilationFailed(String(describing: error))
        }

        self.backgroundPipeline = try Self.pipeline(
            device: device,
            library: library,
            vertex: "cell_bg_vertex",
            fragment: "cell_bg_fragment",
            pixelFormat: pixelFormat
        )
        self.textPipeline = try Self.pipeline(
            device: device,
            library: library,
            vertex: "cell_text_vertex",
            fragment: "cell_text_fragment",
            pixelFormat: pixelFormat
        )
        self.blitPipeline = try Self.pipeline(
            device: device,
            library: library,
            vertex: "blit_vertex",
            fragment: "blit_fragment",
            pixelFormat: pixelFormat
        )
    }

    private static func pipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String,
        pixelFormat: MTLPixelFormat,
        premultiplied: Bool = false
    ) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)

        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = pixelFormat
        attachment.isBlendingEnabled = true
        // Source-alpha blending in the attachment's own space. The attachment
        // is a non-sRGB format, so no automatic conversion happens and text
        // blends gamma-incorrectly. That makes text weight look normal,
        // because it is what programs' colours and fonts are tuned against.
        // Doing it in linear space is more correct and looks thinner.
        // Both are defensible, so it will need to become a setting.
        // A premultiplied fragment has already weighted its colour, which is
        // what lets an alpha of zero mean "add" rather than "invisible".
        attachment.sourceRGBBlendFactor = premultiplied ? .one : .sourceAlpha
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw RendererError.pipelineCreationFailed(String(describing: error))
        }
    }
}
