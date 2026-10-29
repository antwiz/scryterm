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

    struct SurfaceUniforms {
        float4 base;
        float4 vignette_color;
        float2 origin;
        float2 size;
        float  pass_scale;
        float  grain_scale;
        float  cell_height;
        float  strength;
        float  vignette;
        uint   texture;
    };

    constexpr constant uint TEXTURE_NONE  = 0;
    constexpr constant uint TEXTURE_PAPER = 1;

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

    // ------------------------------------------------------------------- surface

    static inline bool surface_active(constant SurfaceUniforms& s) {
        return s.texture != TEXTURE_NONE || s.vignette > 0.0;
    }

    static inline float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    static inline float value_noise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float a = hash21(i);
        float b = hash21(i + float2(1.0, 0.0));
        float c = hash21(i + float2(0.0, 1.0));
        float d = hash21(i + float2(1.0, 1.0));
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    static inline float fbm(float2 p, int octaves) {
        float sum = 0.0;
        float amplitude = 0.5;
        for (int i = 0; i < octaves; i++) {
            sum += amplitude * value_noise(p);
            // Offset each octave so their lattices never line up into a grid.
            p = p * 2.03 + float2(17.1, 9.7);
            amplitude *= 0.5;
        }
        return sum;
    }

    /// Rag paper: tone that wanders over several cells, a finer cloud within
    /// one, short fibres, sparse foxing -- the brown spots old paper gets --
    /// and per-pixel grain. All of it darkens, and browns more than it greys,
    /// which is how paper ages.
    ///
    /// It runs for every pixel of every redraw, so each term is as cheap as it
    /// can be and still read: three octaves where a fourth was invisible, and
    /// the costlier masks only where their cheap half says they could show.
    static inline float3 paper(float3 base, float2 cells, float2 grain_pixel, float strength) {
        float blotch = fbm(cells / 6.0, 3);
        float cloud = fbm(cells * 0.9 + float2(31.7, 11.3), 2);

        // Short strands in two loose directions. One direction, stretched
        // long, reads as brushed metal rather than paper.
        float along = value_noise(float2(cells.x * 1.1 + cells.y * 0.3, cells.y * 4.0)
                                  + float2(7.3, 2.1));
        float across = value_noise(float2(cells.x * 4.0, cells.y * 1.2 - cells.x * 0.4)
                                   + float2(1.9, 5.5));
        float fibre = smoothstep(0.80, 0.98, along) + 0.6 * smoothstep(0.84, 0.99, across);

        float foxing = smoothstep(0.72, 0.9, value_noise(cells * 1.7 + float2(4.2, 9.1)));
        if (foxing > 0.0) {
            foxing *= smoothstep(0.55, 0.8, fbm(cells / 2.5 + float2(13.0, 2.0), 2));
        }
        float grain = hash21(grain_pixel) - 0.5;

        float dark = 0.17 * smoothstep(0.25, 0.75, blotch)
                   + 0.06 * (cloud - 0.45)
                   + 0.03 * fibre
                   + 0.10 * foxing
                   + 0.035 * grain;
        float3 shade = 1.0 - strength * dark * float3(0.8, 1.0, 1.35);
        return base * clamp(shade, 0.0, 1.2);
    }

    /// The surface at one pixel of the current pass, which may be the grid at
    /// native size or the final, magnified target.
    static inline float3 apply_surface(float3 color, float2 pass_pixel,
                                       constant SurfaceUniforms& s) {
        float2 target = s.origin + pass_pixel * s.pass_scale;
        // Snapped to a grain pixel's centre, so magnified padding is as
        // blocky as the magnified grid beside it.
        float2 grain_pixel = floor(target / s.grain_scale) + 0.5;
        float2 cells = grain_pixel / max(1.0, s.cell_height);

        if (s.texture == TEXTURE_PAPER) {
            color = paper(color, cells, grain_pixel, s.strength);
        }
        if (s.vignette > 0.0) {
            float2 centred = (target / s.size - 0.5) * 2.0;
            float edge = smoothstep(0.45, 1.0, length(centred) * 0.70711);
            if (s.texture == TEXTURE_PAPER && edge > 0.0) {
                // An aged sheet does not darken in a perfect ellipse.
                edge *= 0.7 + 0.6 * fbm(cells / 3.0 + float2(3.1, 8.7), 2);
            }
            float amount = clamp(edge * s.vignette, 0.0, 1.0);
            color *= mix(float3(1.0), s.vignette_color.rgb, amount);
        }
        return color;
    }

    struct SurfaceOut {
        float4 position [[position]];
    };

    /// The whole target, so the surface reaches the padding.
    vertex SurfaceOut surface_vertex(uint vertex_id [[vertex_id]]) {
        SurfaceOut out;
        out.position = float4(quad_corner(vertex_id) * 2.0 - 1.0, 0.0, 1.0);
        return out;
    }

    fragment float4 surface_fragment(SurfaceOut in [[stage_in]],
                                     constant SurfaceUniforms& s [[buffer(0)]]) {
        return float4(apply_surface(s.base.rgb, in.position.xy, s), 1.0);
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
                               const device CellBackground* cells [[buffer(1)]],
                               constant SurfaceUniforms& s [[buffer(2)]]) {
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

        // Under a surface, the surface pass has already painted every cell
        // that kept the default background. Drawing it again would evaluate
        // the texture twice per pixel for an identical result, so collapse it
        // to nothing.
        if (surface_active(s) && out.glow <= 0.0
            && all(abs(out.color - s.base) < 0.5 / 255.0)) {
            out.position = float4(0.0);
        }
        return out;
    }

    fragment float4 cell_bg_fragment(BgOut in [[stage_in]],
                                     constant SurfaceUniforms& s [[buffer(0)]]) {
        if (in.color.a <= 0.0 && in.glow <= 0.0) { discard_fragment(); }
        float3 rgb = in.color.rgb;
        // Paint on paper still shows the paper.
        if (surface_active(s)) { rgb = apply_surface(rgb, in.position.xy, s); }
        // A recently changed cell lifts its own background slightly. Subtle on
        // purpose: this is the mechanism demonstrating itself, not a design.
        rgb += in.glow * 0.25;
        return float4(rgb, max(in.color.a, in.glow * 0.5));
    }

    // ------------------------------------------------------------- particles

    struct ParticleVertex {
        float2 origin;
        float2 velocity;
        float  born;
        float  lifetime;
        float  size;
        float  gravity;
        uchar4 color;
        uint   shape;
    };

    struct ParticleOut {
        float4 position [[position]];
        float4 color;
        float2 local;
        uint   shape [[flat]];
    };

    /// Where a particle is now, from what it was born with: the CPU never
    /// touches a live particle, so a thousand of them cost it nothing.
    vertex ParticleOut particle_vertex(uint vertex_id [[vertex_id]],
                                      uint instance_id [[instance_id]],
                                      constant Uniforms& u [[buffer(0)]],
                                      const device ParticleVertex* particles [[buffer(1)]]) {
        ParticleVertex p = particles[instance_id];
        float age = u.time - p.born;
        float life = clamp(age / max(p.lifetime, 0.001), 0.0, 1.0);
        float2 center = u.grid_origin + p.origin + p.velocity * age
                      + float2(0.0, 0.5 * p.gravity * age * age);
        // Shrinks as it fades, so a burst thins out rather than just dimming.
        float size = p.size * (1.0 - 0.5 * life);
        float2 corner = quad_corner(vertex_id);

        ParticleOut out;
        out.position = (age < 0.0 || age > p.lifetime)
            ? float4(0.0)
            : pixel_to_clip(center + (corner - 0.5) * size, u.screen_size);
        out.color = float4(p.color) / 255.0;
        out.color.a *= 1.0 - life;
        out.local = corner * 2.0 - 1.0;
        out.shape = p.shape;
        return out;
    }

    fragment float4 particle_fragment(ParticleOut in [[stage_in]]) {
        if (in.shape == 1 && dot(in.local, in.local) > 1.0) { discard_fragment(); }
        return in.color;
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
