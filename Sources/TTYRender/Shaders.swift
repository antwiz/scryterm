/// The Metal source for both passes, compiled at runtime.
///
/// Runtime compilation rather than a precompiled `.metallib` is deliberate:
/// user-authored shaders are the point of this project, so the runtime
/// compilation path has to work anyway. Having the built-in shaders take the
/// same path means it is exercised on every launch rather than only when
/// someone loads a custom shader.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 screen_size;
        float2 cell_size;
        float2 grid_origin;
        float2 atlas_grayscale_size;
        float2 atlas_color_size;
        uint2  grid_size;
        float  time;
        float  glow_strength;
        uint   effects_enabled;
        float  glow_decay;
    };

    struct CellVertex {
        ushort2 atlas_origin;
        ushort2 atlas_size;
        short2  bearing;
        short2  grid_position;
        uchar4  color;
        // x: atlas kind, y: flags, z: role, w: emphasis
        uchar4  attributes;
        float   glow;
        float   age;
        float   depth;
    };

    struct CellBackground {
        uchar4 color;
        // x: role, y: emphasis
        uchar4 attributes;
        float  glow;
        float  age;
    };

    constexpr constant uchar FLAG_SOLID  = 1 << 0;
    constexpr constant uchar FLAG_CURSOR = 1 << 1;

    constexpr constant uchar ATLAS_GRAYSCALE = 0;
    constexpr constant uchar ATLAS_COLOR     = 1;

    /// Pixel rectangle to clip-space. The surface's origin is top-left and
    /// clip space is bottom-up, hence the Y flip.
    static inline float4 pixel_to_clip(float2 pixel, float2 screen_size) {
        float2 ndc = pixel / screen_size * 2.0 - 1.0;
        return float4(ndc.x, -ndc.y, 0.0, 1.0);
    }

    /// The unit quad corner for a triangle-strip vertex: 0,1,2,3 ->
    /// (0,0) (0,1) (1,0) (1,1).
    static inline float2 quad_corner(uint vertex_id) {
        return float2(float((vertex_id & 2) >> 1), float(vertex_id & 1));
    }

    /// How strongly the recency effect applies to a cell.
    ///
    /// This is the payoff of carrying `age` per cell: the falloff is a function
    /// of when *this cell's content* changed, which a post-process shader over a
    /// finished frame cannot know. A freshly changed cell glows and settles over
    /// roughly a third of a second.
    static inline float recency(float age, float strength, float decay, uint enabled) {
        if (enabled == 0 || strength <= 0.0) { return 0.0; }
        return strength * exp(-age * decay);
    }

    // ---------------------------------------------------------------- background

    struct BgOut {
        float4 position [[position]];
        float4 color;
        float  glow;
    };

    vertex BgOut cell_bg_vertex(uint vertex_id [[vertex_id]],
                               uint instance_id [[instance_id]],
                               constant Uniforms& u [[buffer(0)]],
                               const device CellBackground* cells [[buffer(1)]]) {
        CellBackground cell = cells[instance_id];

        uint column = instance_id % u.grid_size.x;
        uint row = instance_id / u.grid_size.x;

        float2 corner = quad_corner(vertex_id);
        float2 pixel = u.grid_origin
                     + float2(float(column), float(row)) * u.cell_size
                     + corner * u.cell_size;

        BgOut out;
        out.position = pixel_to_clip(pixel, u.screen_size);
        out.color = float4(cell.color) / 255.0;
        out.glow = recency(cell.age, u.glow_strength, u.glow_decay, u.effects_enabled);
        return out;
    }

    fragment float4 cell_bg_fragment(BgOut in [[stage_in]]) {
        if (in.color.a <= 0.0 && in.glow <= 0.0) { discard_fragment(); }
        // A recently changed cell lifts its own background slightly. Subtle on
        // purpose: this is the mechanism demonstrating itself, not a design.
        float3 rgb = in.color.rgb + in.glow * 0.25;
        return float4(rgb, max(in.color.a, in.glow * 0.5));
    }

    // -------------------------------------------------------------- upscale

    struct BlitUniforms {
        float2 screen_size;
        float2 dest_origin;
        float2 dest_size;
        float2 source_size;
    };

    struct BlitOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex BlitOut blit_vertex(uint vertex_id [[vertex_id]],
                              constant BlitUniforms& u [[buffer(0)]]) {
        float2 corner = quad_corner(vertex_id);
        BlitOut out;
        out.position = pixel_to_clip(u.dest_origin + corner * u.dest_size,
                                     u.screen_size);
        out.uv = corner;
        return out;
    }

    fragment float4 blit_fragment(BlitOut in [[stage_in]],
                                  texture2d<float> source [[texture(0)]]) {
        // Nearest, and only ever an integer scale factor. Anything else
        // resamples the grid and turns crisp pixels into mush -- which is the
        // entire thing pixel art is about.
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        return source.sample(nearest, in.uv);
    }

    // ---------------------------------------------------------------------- text

    struct TextOut {
        float4 position [[position]];
        float2 atlas_uv;
        float4 color;
        float  glow;
        uint   atlas;
        uint   solid;
    };

    vertex TextOut cell_text_vertex(uint vertex_id [[vertex_id]],
                                   uint instance_id [[instance_id]],
                                   constant Uniforms& u [[buffer(0)]],
                                   const device CellVertex* cells [[buffer(1)]]) {
        CellVertex cell = cells[instance_id];
        float2 corner = quad_corner(vertex_id);

        // The cell's top-left corner. Bearings arrive already relative to it
        // -- the CPU folds the baseline into a glyph's -- so text and solid
        // rectangles position the same way.
        float2 cell_origin = u.grid_origin
                           + float2(float(cell.grid_position.x),
                                    float(cell.grid_position.y)) * u.cell_size;

        float2 size = float2(cell.atlas_size);
        float2 pixel = cell_origin + float2(cell.bearing) + corner * size;

        // Depth shifts a cell within its plane, which is what parallax between
        // layers is made of. Zero for everything today.
        pixel += cell.depth * (pixel - u.screen_size * 0.5) * 0.02;

        TextOut out;
        out.position = pixel_to_clip(pixel, u.screen_size);
        out.solid = (cell.attributes.y & FLAG_SOLID) != 0 ? 1 : 0;
        out.atlas = cell.attributes.x;

        float2 atlas_size = out.atlas == ATLAS_COLOR ? u.atlas_color_size
                                                     : u.atlas_grayscale_size;
        out.atlas_uv = (float2(cell.atlas_origin) + corner * size) / atlas_size;

        out.color = float4(cell.color) / 255.0;
        out.glow = recency(cell.age, u.glow_strength, u.glow_decay, u.effects_enabled)
                 + cell.glow;
        return out;
    }

    fragment float4 cell_text_fragment(TextOut in [[stage_in]],
                                       texture2d<float> grayscale [[texture(0)]],
                                       texture2d<float> color [[texture(1)]]) {
        constexpr sampler atlas_sampler(filter::nearest, address::clamp_to_edge);

        float4 result;
        if (in.solid != 0) {
            // Underlines, strikethroughs, cursors: no glyph to sample.
            result = in.color;
        } else if (in.atlas == ATLAS_COLOR) {
            // Already premultiplied BGRA from CoreGraphics, and carrying its
            // own color -- an emoji must not be tinted by the cell foreground.
            float4 texel = color.sample(atlas_sampler, in.atlas_uv);
            result = float4(texel.rgb, texel.a) * in.color.a;
        } else {
            // A coverage mask, tinted by the cell foreground.
            float coverage = grayscale.sample(atlas_sampler, in.atlas_uv).r;
            result = float4(in.color.rgb, in.color.a * coverage);
        }

        if (in.glow > 0.0) {
            // Emissive, so the glow reads on dark backgrounds where a simple
            // brightness increase would be invisible.
            result.rgb += in.glow * result.a * 0.9;
        }
        return result;
    }
    """
}
