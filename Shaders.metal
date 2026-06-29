#include <metal_stdlib>
using namespace metal;

// ============================================================
// SHARED TYPES
// ============================================================
struct PointerData {
    float2 position;    // normalized 0..1
    float2 velocity;    // normalized delta
    float  pressure;    // 0..1
    float  active;      // 0 or 1
    float  time;
    int    mode;        // 0=Water, 1=Sand, 2=Snow, 3=Space
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

// ============================================================
// NOISE UTILITIES
// ============================================================
float hash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
}

float noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i + float2(0,0)), hash(i + float2(1,0)), u.x),
               mix(hash(i + float2(0,1)), hash(i + float2(1,1)), u.x), u.y);
}

float fbm(float2 p) {
    float v = 0.0; float a = 0.5;
    for (int i = 0; i < 5; i++) { v += a * noise(p); p = p * 2.1 + float2(0.3); a *= 0.5; }
    return v;
}

// ============================================================
// COMPUTE: WAVE SIMULATION (Water & Snow share)
// ============================================================
kernel void updateWaves(texture2d<float, access::read>  curr [[texture(0)]],
                        texture2d<float, access::read>  prev [[texture(1)]],
                        texture2d<float, access::write> next [[texture(2)]],
                        constant PointerData           &ptr  [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]])
{
    uint W = curr.get_width(), H = curr.get_height();
    if (gid.x >= W || gid.y >= H) return;

    float c = curr.read(gid).r;
    float p = prev.read(gid).r;
    float n = curr.read(uint2(gid.x, max(gid.y, 1u)-1)).r;
    float s = curr.read(uint2(gid.x, min(gid.y+1, H-1))).r;
    float e = curr.read(uint2(min(gid.x+1, W-1), gid.y)).r;
    float w = curr.read(uint2(max(gid.x, 1u)-1, gid.y)).r;

    // Wave speed varies by mode: water faster, snow slower/stickier
    float speed   = (ptr.mode == 2) ? 0.30 : 0.48;
    float damping = (ptr.mode == 2) ? 0.97 : 0.993;

    float nxt = (c * 2.0 - p + (n + s + e + w - 4.0*c) * speed) * damping;

    if (ptr.active > 0.5) {
        float aspect = float(W) / float(H);
        float2 uv    = float2(gid) / float2(W, H);
        float2 d     = uv - ptr.position; d.x *= aspect;
        float  dist  = length(d);
        float  r     = 0.008 + ptr.pressure * 0.06;
        if (dist < r) {
            float inf = (1.0 - dist/r) * ptr.pressure;
            // Snow: push down harder + stick
            nxt -= inf * ((ptr.mode == 2) ? 0.8 : 0.5);
        }
    }

    nxt = clamp(nxt, -1.0, 1.0);
    next.write(float4(nxt, 0, 0, 1), gid);
}

// ============================================================
// COMPUTE: SAND HEIGHT (persistent deformation)
// ============================================================
kernel void updateSand(texture2d<float, access::read>  curr [[texture(0)]],
                       texture2d<float, access::write> next [[texture(2)]],
                       constant PointerData           &ptr  [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]])
{
    uint W = curr.get_width(), H = curr.get_height();
    if (gid.x >= W || gid.y >= H) return;

    float h = curr.read(gid).r;
    // Very slow relaxation — sand holds its shape
    float h_n = curr.read(uint2(gid.x, max(gid.y,1u)-1)).r;
    float h_s = curr.read(uint2(gid.x, min(gid.y+1,H-1))).r;
    float h_e = curr.read(uint2(min(gid.x+1,W-1), gid.y)).r;
    float h_w = curr.read(uint2(max(gid.x,1u)-1, gid.y)).r;
    float avg  = (h_n+h_s+h_e+h_w)*0.25;
    h = mix(h, avg, 0.005); // very slight smoothing

    if (ptr.active > 0.5) {
        float aspect = float(W)/float(H);
        float2 uv    = float2(gid)/float2(W,H);
        float2 d     = uv - ptr.position; d.x *= aspect;
        float  dist  = length(d);
        float  r     = 0.012 + ptr.pressure * 0.05;
        if (dist < r) {
            float inf = (1.0 - dist/r) * ptr.pressure * 0.025;
            h -= inf;
        }
        // Drag effect: build a ridge in the direction of movement
        float2 vel = ptr.velocity;
        float  velLen = length(vel);
        if (velLen > 0.0001) {
            float2 ridgePos = ptr.position + normalize(vel) * 0.02;
            float2 d2       = uv - ridgePos; d2.x *= aspect;
            float  dist2    = length(d2);
            float  r2       = 0.008 + ptr.pressure * 0.02;
            if (dist2 < r2) {
                float inf2 = (1.0 - dist2/r2) * ptr.pressure * velLen * 0.3;
                h += inf2;
            }
        }
    }

    h = clamp(h, -1.0, 1.0);
    next.write(float4(h, 0, 0, 1), gid);
}

// ============================================================
// COMPUTE: COSMIC DUST (N-body style gravity pull)
// ============================================================
kernel void updateDust(texture2d<float, access::read>  curr [[texture(0)]],
                       texture2d<float, access::read>  vel_curr [[texture(1)]],
                       texture2d<float, access::write> next [[texture(2)]],
                       texture2d<float, access::write> vel_next [[texture(3)]],
                       constant PointerData           &ptr  [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]])
{
    uint W = curr.get_width(), H = curr.get_height();
    if (gid.x >= W || gid.y >= H) return;

    float2 pos = curr.read(gid).rg;
    float2 vel = vel_curr.read(gid).rg;

    // Gravity toward pointer when active
    if (ptr.active > 0.5) {
        float2 toPtr = ptr.position - pos;
        float  dist2 = dot(toPtr, toPtr) + 0.001;
        float  force = ptr.pressure * 0.00008 / dist2;
        vel += normalize(toPtr) * force;
    }

    // Gentle swirl around center always
    float2 center = float2(0.5, 0.5);
    float2 toC    = center - pos;
    vel += float2(-toC.y, toC.x) * 0.00002;

    vel *= 0.994; // damping
    pos += vel;

    // Wrap around
    pos = fract(pos + float2(1,1));

    next.write(float4(pos, 0, 1), gid);
    vel_next.write(float4(vel, 0, 1), gid);
}

// ============================================================
// FULLSCREEN QUAD VERTEX SHADER (shared)
// ============================================================
vertex VertexOut vertexMain(uint vid [[vertex_id]]) {
    float2 pos[6] = { float2(-1,-1), float2(1,-1), float2(-1,1),
                      float2(1,-1),  float2(1,1),  float2(-1,1) };
    float2 uvs[6] = { float2(0,1), float2(1,1), float2(0,0),
                      float2(1,1), float2(1,0), float2(0,0) };
    VertexOut o; o.position = float4(pos[vid],0,1); o.uv = uvs[vid];
    return o;
}

// ============================================================
// FRAGMENT: WATER WORLD
// ============================================================
fragment float4 fragmentWater(VertexOut in [[stage_in]],
                              texture2d<float, access::sample> hmap [[texture(0)]],
                              constant PointerData &ptr [[buffer(0)]])
{
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float h = hmap.sample(s, in.uv).r;

    float2 ts = float2(1.0/hmap.get_width(), 1.0/hmap.get_height());
    float hL = hmap.sample(s, in.uv - float2(ts.x,0)).r;
    float hR = hmap.sample(s, in.uv + float2(ts.x,0)).r;
    float hU = hmap.sample(s, in.uv - float2(0,ts.y)).r;
    float hD = hmap.sample(s, in.uv + float2(0,ts.y)).r;
    float3 normal = normalize(float3((hL-hR)*18.0, (hD-hU)*18.0, 1.0));

    float3 light = normalize(float3(0.3, 0.6, 1.0));
    float  diff  = max(dot(normal, light), 0.0);
    float3 half_ = normalize(light + float3(0,0,1));
    float  spec  = pow(max(dot(normal, half_), 0.0), 96.0);

    // Deep ocean palette
    float3 deep   = float3(0.01, 0.02, 0.08);
    float3 mid    = float3(0.02, 0.12, 0.35);
    float3 crest  = float3(0.05, 0.40, 0.80);
    float3 foam   = float3(0.6,  0.9,  1.0);

    float  t = smoothstep(-0.2, 0.2, h);
    float3 base = mix(mix(deep, mid, t*0.5), crest, t);

    // Foam on crests
    float  foamAmt = smoothstep(0.15, 0.3, h);
    base = mix(base, foam, foamAmt * 0.9);

    float3 col = base * (0.3 + diff * 0.8) + spec * float3(0.8, 0.9, 1.0) * 0.9;

    // Subtle glow in valleys (bioluminescence)
    float glow = smoothstep(-0.1, -0.3, h);
    col += float3(0.0, 0.3, 0.8) * glow * 0.4;

    // Vignette
    float2 uv2 = in.uv * 2.0 - 1.0;
    float  vig = 1.0 - smoothstep(0.6, 1.4, length(uv2));
    col *= vig * 0.5 + 0.5;

    return float4(col, 1.0);
}

// ============================================================
// FRAGMENT: ZEN SAND
// ============================================================
fragment float4 fragmentSand(VertexOut in [[stage_in]],
                             texture2d<float, access::sample> hmap [[texture(0)]],
                             constant PointerData &ptr [[buffer(0)]])
{
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float h = hmap.sample(s, in.uv).r;

    float2 ts = float2(1.0/hmap.get_width(), 1.0/hmap.get_height());
    float hL = hmap.sample(s, in.uv - float2(ts.x,0)).r;
    float hR = hmap.sample(s, in.uv + float2(ts.x,0)).r;
    float hU = hmap.sample(s, in.uv - float2(0,ts.y)).r;
    float hD = hmap.sample(s, in.uv + float2(0,ts.y)).r;
    float3 normal = normalize(float3((hL-hR)*12.0, (hD-hU)*12.0, 1.0));

    float3 light = normalize(float3(-0.4, 0.7, 1.0));
    float  diff  = max(dot(normal, light), 0.0);

    // Warm monochrome sand palette
    float3 dark  = float3(0.06, 0.04, 0.02);
    float3 sand  = float3(0.55, 0.42, 0.26);
    float3 light_= float3(0.88, 0.76, 0.55);

    float  t = smoothstep(-0.5, 0.5, h);
    float3 base = mix(dark, mix(sand, light_, diff), t);

    // Micro grain texture
    float grain = noise(in.uv * 800.0) * 0.06;
    base += grain;

    // Groove highlights (slope edges)
    float slope = length(float2(hL-hR, hD-hU));
    float3 groove = float3(0.9, 0.8, 0.6);
    base = mix(base, groove, slope * 3.0);

    // Warm ambient glow
    float2 uv2 = in.uv * 2.0 - 1.0;
    float  vig = 1.0 - smoothstep(0.5, 1.3, length(uv2));
    base *= vig * 0.6 + 0.4;
    base += float3(0.15, 0.08, 0.02) * 0.3; // warm tone

    return float4(base, 1.0);
}

// ============================================================
// FRAGMENT: SNOW FIELD
// ============================================================
fragment float4 fragmentSnow(VertexOut in [[stage_in]],
                             texture2d<float, access::sample> hmap [[texture(0)]],
                             constant PointerData &ptr [[buffer(0)]])
{
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float h = hmap.sample(s, in.uv).r;

    float2 ts = float2(1.0/hmap.get_width(), 1.0/hmap.get_height());
    float hL = hmap.sample(s, in.uv - float2(ts.x,0)).r;
    float hR = hmap.sample(s, in.uv + float2(ts.x,0)).r;
    float hU = hmap.sample(s, in.uv - float2(0,ts.y)).r;
    float hD = hmap.sample(s, in.uv + float2(0,ts.y)).r;
    float3 normal = normalize(float3((hL-hR)*14.0, (hD-hU)*14.0, 1.0));

    float3 moonLight = normalize(float3(0.2, 0.5, 1.0));
    float  diff      = max(dot(normal, moonLight), 0.0);
    float3 half_     = normalize(moonLight + float3(0,0,1));
    float  spec      = pow(max(dot(normal, half_), 0.0), 80.0) * 0.6;

    float3 deep  = float3(0.03, 0.05, 0.12);  // compressed snow shadow
    float3 snow  = float3(0.78, 0.82, 0.92);
    float3 white = float3(0.96, 0.97, 1.0);

    float  t = smoothstep(-0.6, 0.0, h);
    float3 base = mix(deep, mix(snow, white, diff), t);
    base += spec;

    // Ice crack effect in deep depressions
    float crack = smoothstep(-0.4, -0.2, h) * noise(in.uv * 200.0 + 0.5);
    base += float3(0.2, 0.5, 0.8) * crack * 0.4;

    // Falling snow particles (using noise+time)
    float snowfall = smoothstep(0.92, 1.0, noise(in.uv * 120.0 + float2(ptr.time * 0.03, ptr.time * 0.07)));
    base += snowfall * float3(0.9, 0.95, 1.0) * 0.5;

    float2 uv2 = in.uv * 2.0 - 1.0;
    float  vig = 1.0 - smoothstep(0.5, 1.4, length(uv2));
    base *= vig * 0.7 + 0.3;
    base += float3(0.02, 0.04, 0.12) * 0.5;

    return float4(base, 1.0);
}

// ============================================================
// FRAGMENT: COSMIC DUST (point-rendered from compute)
// ============================================================
// Background starfield fragment (full-screen quad)
fragment float4 fragmentSpace(VertexOut in [[stage_in]],
                              texture2d<float, access::sample> hmap [[texture(0)]],
                              constant PointerData &ptr [[buffer(0)]])
{
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float  h   = hmap.sample(s, in.uv).r;
    float2 uv  = in.uv;

    // Deep space background
    float3 bg = float3(0.0, 0.0, 0.02);

    // Starfield
    float star = noise(uv * 300.0);
    star = smoothstep(0.95, 1.0, star);
    bg += star * float3(0.8, 0.9, 1.0);

    // Nebula colour
    float neb  = fbm(uv * 4.0 + ptr.time * 0.005);
    float3 nebC = mix(float3(0.2, 0.0, 0.4), float3(0.0, 0.3, 0.6), neb);
    bg = mix(bg, nebC, neb * 0.35);

    // Gravitational distortion near pointer
    if (ptr.active > 0.5) {
        float2 d    = uv - ptr.position;
        float  dist = length(d);
        float  pull = ptr.pressure * 0.03 / (dist + 0.01);
        float3 glow = float3(0.4, 0.1, 0.8) * pull;
        bg += glow;
    }

    // Particle density in heightmap
    float particles = h; // re-use heightmap as a density field for dust
    float3 dustCol  = mix(float3(0.3, 0.0, 0.6), float3(0.0, 0.5, 1.0), uv.x);
    bg += abs(particles) * dustCol * 1.5;

    // Vignette
    float2 uv2 = uv*2.0-1.0;
    float  vig = 1.0 - smoothstep(0.4, 1.2, length(uv2));
    bg *= vig * 0.6 + 0.4;

    return float4(bg, 1.0);
}
