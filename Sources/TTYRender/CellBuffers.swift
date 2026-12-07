import Metal
import simd

public enum RendererError: Error, CustomStringConvertible {
    case noMetalDevice
    case textureAllocationFailed(size: Int, format: MTLPixelFormat)
    case bufferAllocationFailed(bytes: Int)
    case shaderCompilationFailed(String)
    case pipelineCreationFailed(String)

    public var description: String {
        switch self {
        case .noMetalDevice:
            return "no Metal device available"
        case .textureAllocationFailed(let size, let format):
            return "could not allocate a \(size)x\(size) \(format) texture"
        case .bufferAllocationFailed(let bytes):
            return "could not allocate a \(bytes) byte buffer"
        case .shaderCompilationFailed(let message):
            return "shader compilation failed: \(message)"
        case .pipelineCreationFailed(let message):
            return "pipeline creation failed: \(message)"
        }
    }
}

/// Per-cell attributes that drive effects.
///
/// This is the payload a post-process shader cannot have. Once one runs,
/// every per-cell semantic has already been flattened into RGBA, so effects
/// there can only be functions of screen position and time.
///
/// Carrying these per cell is what makes an effect a function of *what the cell
/// is* -- how recently it changed, what role it plays in the theme, how much
/// the theme wants it emphasized, which depth layer it belongs to.
public struct CellEffects: Equatable, Sendable {
    /// Semantic role, for themes that colour or animate by meaning rather than
    /// by SGR attributes. Currently only ``plain`` is produced; the shader
    /// already reads it, so wiring a source (OSC 133 prompt marks, hyperlink
    /// spans, search hits) is additive.
    public enum Role: UInt8, Sendable {
        case plain = 0
        case prompt = 1
        case input = 2
        case output = 3
        case error = 4
        case hyperlink = 5
        case searchHit = 6
    }

    public var role: Role = .plain
    /// How strongly the theme wants this cell to stand out, 0-255.
    public var emphasis: UInt8 = 0
    /// Seconds since this cell's content last changed. Drives the recency
    /// effect; large values mean "settled long ago".
    public var age: Float = .greatestFiniteMagnitude
    /// Depth layer, for parallax and focus effects. 0 is the text plane.
    public var depth: Float = 0

    public static let none = CellEffects()
}

/// One instance of the text pass: a single glyph at a single grid position.
///
/// 36 bytes. Four of them are `glow`/`age`/`depth`, less what packing
/// recovers, and they are the entire point -- see
/// ``CellEffects``.
///
/// Field order and types mirror the Metal struct exactly. Every member is
/// 4-byte aligned or smaller in a way that packs identically on both sides,
/// and `cellVertexLayoutMatchesShader` asserts the total size.
public struct CellVertex: Equatable, Sendable {
    /// Glyph position within its atlas, in pixels.
    public var atlasOrigin: SIMD2<UInt16>
    /// Glyph size in pixels.
    public var atlasSize: SIMD2<UInt16>
    /// Offset from the cell's pen position to the glyph bitmap's top-left.
    public var bearing: SIMD2<Int16>
    /// Column and row, in cells. Row is signed so overscan rows above the
    /// viewport can be drawn.
    public var gridPosition: SIMD2<Int16>
    /// Tint for a grayscale glyph; ignored for a color glyph.
    public var color: SIMD4<UInt8>
    /// `atlas kind`, `flags`, `role`, `emphasis`.
    public var attributes: SIMD4<UInt8>
    public var glow: Float
    public var age: Float
    public var depth: Float

    /// Bit positions within `attributes[1]`.
    public struct Flags {
        public static let none: UInt8 = 0
        /// Draw as a solid rectangle rather than sampling an atlas. Used for
        /// underlines, strikethroughs and the cursor, which need no glyph.
        public static let solid: UInt8 = 1 << 0
        /// This glyph is the cursor, so it must not be tinted by min-contrast
        /// rules meant for text.
        public static let cursor: UInt8 = 1 << 1
    }

    public init(
        atlasOrigin: SIMD2<UInt16> = .zero,
        atlasSize: SIMD2<UInt16> = .zero,
        bearing: SIMD2<Int16> = .zero,
        gridPosition: SIMD2<Int16>,
        color: SIMD4<UInt8>,
        kind: GlyphPlacement.Kind = .grayscale,
        flags: UInt8 = Flags.none,
        effects: CellEffects = .none,
        glow: Float = 0
    ) {
        self.atlasOrigin = atlasOrigin
        self.atlasSize = atlasSize
        self.bearing = bearing
        self.gridPosition = gridPosition
        self.color = color
        self.attributes = SIMD4(kind.rawValue, flags, effects.role.rawValue, effects.emphasis)
        self.glow = glow
        self.age = effects.age
        self.depth = effects.depth
    }
}

/// One instance of the background pass: one cell's background.
public struct CellBackground: Equatable, Sendable {
    public var color: SIMD4<UInt8>
    /// `role`, `emphasis`, unused, unused.
    public var attributes: SIMD4<UInt8>
    public var glow: Float
    public var age: Float

    public init(
        color: SIMD4<UInt8>,
        effects: CellEffects = .none,
        glow: Float = 0
    ) {
        self.color = color
        self.attributes = SIMD4(effects.role.rawValue, effects.emphasis, 0, 0)
        self.glow = glow
        self.age = effects.age
    }

    public static let transparent = CellBackground(color: .zero)
}

/// Frame-constant values shared by both passes.
///
/// No projection matrix: a grid's geometry is `gridPosition * cellSize +
/// gridOrigin`, so the vertex shader derives clip space from `screenSize`
/// directly. One less thing whose alignment has to agree across the language
/// boundary.
public struct Uniforms: Equatable, Sendable {
    public var screenSize: SIMD2<Float>
    public var cellSize: SIMD2<Float>
    /// Top-left of the grid within the surface, in pixels -- the window padding.
    public var gridOrigin: SIMD2<Float>
    public var atlasGrayscaleSize: SIMD2<Float>
    public var atlasColorSize: SIMD2<Float>
    /// Columns and rows, needed to turn an instance id into a grid position.
    public var gridSize: SIMD2<UInt32>
    /// Seconds since the renderer started, for time-varying effects.
    public var time: Float
    /// Global multiplier on the recency effect. Zero disables it.
    public var glowStrength: Float
    /// Nonzero enables the effect attributes. Kept as a switch so the plain
    /// path can be compared against directly.
    public var effectsEnabled: UInt32
    /// Exponential decay rate of the recency effect, in inverse seconds.
    /// Higher fades faster; 12 puts the visible tail at roughly a third of a
    /// second.
    public var glowDecay: Float

    public init(
        screenSize: SIMD2<Float>,
        cellSize: SIMD2<Float>,
        gridOrigin: SIMD2<Float>,
        atlasGrayscaleSize: SIMD2<Float>,
        atlasColorSize: SIMD2<Float>,
        gridSize: SIMD2<UInt32>,
        time: Float,
        glowStrength: Float,
        glowDecay: Float,
        effectsEnabled: Bool
    ) {
        self.screenSize = screenSize
        self.cellSize = cellSize
        self.gridOrigin = gridOrigin
        self.atlasGrayscaleSize = atlasGrayscaleSize
        self.atlasColorSize = atlasColorSize
        self.gridSize = gridSize
        self.time = time
        self.glowStrength = glowStrength
        self.effectsEnabled = effectsEnabled ? 1 : 0
        self.glowDecay = glowDecay
    }
}

/// One particle, as the GPU sees it: what it was born with, never where it is.
///
/// The vertex shader computes the position from these and the frame's time,
/// so a live particle costs the CPU nothing per frame -- it is written once,
/// at its birth, and dropped once it is dead. Kept in agreement with the
/// shader's struct by hand; `particleVerticesMatchTheShaderLayout` pins it.
public struct ParticleVertex: Equatable, Sendable {
    /// Birthplace, in pixels from the grid's top-left.
    public var origin: SIMD2<Float>
    /// Pixels per second.
    public var velocity: SIMD2<Float>
    /// Renderer time of birth, in seconds.
    public var born: Float
    public var lifetime: Float
    /// Width and height, in pixels.
    public var size: Float
    /// Pixels per second squared, downward.
    public var gravity: Float
    public var color: SIMD4<UInt8>
    /// `ParticleEmitter.Shape`'s raw value in the low byte; bit 8 set adds
    /// light to what is under it rather than covering it.
    public var style: UInt32
    /// Per second: how fast the birth velocity bleeds away.
    public var drag: Float
    /// How much the size changes over a lifetime: -0.5 ends at half.
    public var growth: Float
    /// How much of the opacity a flicker can take, 0-1.
    public var flicker: Float
    /// Pixels either side of the path a particle sways.
    public var wobble: Float
    /// Per-particle random, 0-1: the phase of a sway and a flicker, and the
    /// turn of a star.
    public var seed: Float
    /// Device pixels per art pixel; zero draws smooth.
    public var pixel: Float
}

/// Constants for the surface.
///
/// A magnified frame takes two passes -- the grid at native size, then the
/// upscale with its padding -- and the surface is drawn in both. So the shader
/// is told how this pass's pixels map onto the final surface, which is what
/// keeps the grain and the edge continuous across the grid's border.
public struct SurfaceUniforms: Equatable, Sendable {
    /// The background colour the texture modulates.
    public var base: SIMD4<Float>
    public var vignetteColor: SIMD4<Float>
    /// Where this pass's pixel 0 sits on the final surface, in its pixels.
    public var origin: SIMD2<Float>
    /// The final surface's size, which the vignette is measured against.
    public var size: SIMD2<Float>
    /// Final-surface pixels per pixel of this pass.
    public var passScale: Float
    /// Final-surface pixels per grain pixel: the pixel scale, so magnified
    /// grain is as chunky as the magnified text over it.
    public var grainScale: Float
    /// A native cell's height in pixels. The texture's features are sized in
    /// cells, so paper looks the same on a 1x display as on Retina.
    public var cellHeight: Float
    public var strength: Float
    public var vignette: Float
    public var texture: UInt32
}

/// Constants for the upscale pass.
public struct BlitUniforms: Equatable, Sendable {
    public var screenSize: SIMD2<Float>
    public var destinationOrigin: SIMD2<Float>
    public var destinationSize: SIMD2<Float>
    public var sourceSize: SIMD2<Float>

    public init(
        screenSize: SIMD2<Float>,
        destinationOrigin: SIMD2<Float>,
        destinationSize: SIMD2<Float>,
        sourceSize: SIMD2<Float>
    ) {
        self.screenSize = screenSize
        self.destinationOrigin = destinationOrigin
        self.destinationSize = destinationSize
        self.sourceSize = sourceSize
    }
}
