/// The Metal source for both passes, compiled at runtime.
///
/// Runtime compilation rather than a precompiled `.metallib` keeps the
/// shaders in Swift source, which `swift build` compiles with no Metal build
/// step, and next to the GPU structs in `CellBuffers.swift` they must agree
/// with. A compile error surfaces at renderer creation, where
/// `RendererError.shaderCompilationFailed` reports it.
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
            uint   style;
            float  drag;
            float  growth;
            float  flicker;
            float  wobble;
            float  seed;
            float  pixel;
        };

        struct ParticleOut {
            float4 position [[position]];
            float4 color;
            float2 center [[flat]];
            float2 axis [[flat]];
            float2 extent [[flat]];
            float  pixel [[flat]];
            uint   style [[flat]];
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

            float2 gravity = float2(0.0, p.gravity);
            float2 travelled;
            float2 velocity;
            if (p.drag > 0.0) {
                // Linear drag, solved rather than stepped: the shader has no
                // previous frame to step from. A burst slows toward the speed
                // gravity alone holds it at instead of coasting forever.
                float decay = exp(-p.drag * age);
                float reach = (1.0 - decay) / p.drag;
                travelled = p.velocity * reach + gravity / p.drag * (age - reach);
                velocity = p.velocity * decay + gravity / p.drag * (1.0 - decay);
            } else {
                travelled = p.velocity * age + 0.5 * gravity * age * age;
                velocity = p.velocity + gravity * age;
            }
            float2 center = u.grid_origin + p.origin + travelled;

            if (p.wobble > 0.0) {
                // Across the direction of birth, so snow sways sideways as it
                // falls and a bubble sideways as it rises.
                float launch = length(p.velocity);
                float2 heading = launch > 0.001 ? p.velocity / launch : float2(0.0, 1.0);
                float phase = age * 6.2832 * (0.7 + 0.6 * p.seed) + p.seed * 6.2832;
                center += float2(-heading.y, heading.x) * p.wobble * sin(phase);
            }

            uint shape = p.style & 0xFF;
            float size = p.size * max(0.0, 1.0 + p.growth * life);
            float2 axis = float2(1.0, 0.0);
            float2 extent = float2(0.5 * size);
            if (shape == 2) {
                // A spark is a streak along its motion, longer the faster it goes.
                float speed = length(velocity);
                axis = speed > 0.001 ? velocity / speed : axis;
                extent = 0.5 * float2(size + speed * 0.05, size * 0.4);
            } else if (shape == 3) {
                float turn = p.seed * 6.2832;
                axis = float2(cos(turn), sin(turn));
            }

            // An upright square that holds the shape however it is turned, plus
            // an art pixel: a snapped sample can sit half of one outside.
            float reach = (shape == 2 || shape == 3) ? length(extent) : max(extent.x, extent.y);
            reach += p.pixel;
            float2 corner = quad_corner(vertex_id) * 2.0 - 1.0;

            ParticleOut out;
            out.position = (age < 0.0 || age > p.lifetime)
                ? float4(0.0)
                : pixel_to_clip(center + corner * reach, u.screen_size);
            out.color = float4(p.color) / 255.0;
            // A flicker steps rather than glides, like a flame, and needs no
            // frame of its own: a particle is animating while it lives anyway.
            float noise = fract(sin(floor(age * 24.0) + p.seed * 97.0) * 43758.5453);
            out.color.a *= (1.0 - life) * (1.0 - p.flicker * noise);
            out.center = center;
            out.axis = axis;
            out.extent = max(extent, float2(0.001));
            out.pixel = p.pixel;
            out.style = p.style;
            return out;
        }

        /// The shape is evaluated in screen space, so a pixel-art particle can
        /// sample it once per art pixel: every fragment in one samples the same
        /// point, and the particle comes out in hard-edged blocks on a lattice
        /// all particles share, whatever its size or turn.
        ///
        /// Premultiplied out, so one pipeline both covers and adds: an additive
        /// particle reports no coverage and its colour lands on top of whatever
        /// is there.
        fragment float4 particle_fragment(ParticleOut in [[stage_in]]) {
            float2 at = in.position.xy;
            if (in.pixel > 0.0) { at = (floor(at / in.pixel) + 0.5) * in.pixel; }
            float2 d = at - in.center;
            float2 q = float2(dot(d, in.axis), dot(d, float2(-in.axis.y, in.axis.x))) / in.extent;
            if (abs(q.x) > 1.0 || abs(q.y) > 1.0) { discard_fragment(); }

            float r2 = dot(q, q);
            float alpha = in.color.a;
            switch (in.style & 0xFF) {
            case 1:  // dot
                if (r2 > 1.0) { discard_fragment(); }
                break;
            case 2:  // spark: a bright head and a tail that thins away
                alpha *= (1.0 - abs(q.y)) * (0.2 + 0.8 * (q.x * 0.5 + 0.5));
                break;
            case 3: {  // star: four points, an astroid
                float2 arms = sqrt(abs(q));
                if (arms.x + arms.y > 1.0) { discard_fragment(); }
                break;
            }
            case 4:  // ring
                if (r2 > 1.0 || r2 < 0.55) { discard_fragment(); }
                break;
            case 5: {  // glow: soft all the way to the edge
                if (r2 > 1.0) { discard_fragment(); }
                float falloff = 1.0 - sqrt(r2);
                alpha *= falloff * falloff;
                break;
            }
            default:
                break;
            }

            if (in.pixel > 0.0) {
                // Pixel art has no translucency, so partial cover is ordered
                // dither: a fade thins out block by block, as on old hardware.
                const float bayer[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
                uint2 cell = uint2(floor(in.position.xy / in.pixel)) & 3;
                if (alpha <= (bayer[cell.y * 4 + cell.x] + 0.5) / 16.0) { discard_fragment(); }
                alpha = 1.0;
            }
            bool additive = (in.style & 0x100) != 0;
            return float4(in.color.rgb * alpha, additive ? 0.0 : alpha);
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
