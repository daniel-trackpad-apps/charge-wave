// Metal source, compiled at runtime (no separate Metal toolchain needed).
let waveShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float  time;        // nominal seconds on the style's timeline
    float  intensity;
    float2 sizePt;      // drawable size in points
    float  scale;       // backing scale factor
    float  reduceMotion;
    float2 origin;      // MagSafe point, points, bottom-left origin
    float  hasCapture;  // 1 when a snapshot of the screen is bound (texture 0)
    float  level;       // battery level 0…1
    float4 color;       // main tint
    float4 color2;      // highlight tint
    float4 color3;      // deep tint (aurora / frame)
    float4 hud;         // x = particle mode, y = ring scale, z = ring alpha, w = ring fill
};

struct VO { float4 pos [[position]]; };

vertex VO vmain(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    VO o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}
static float hash11(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
static float easeOut(float x, float k) { return 1.0 - pow(1.0 - x, k); }
static float easeInOut(float x) { return x * x * (3.0 - 2.0 * x); }
static float gauss(float x, float w) { return exp(-(x * x) / (w * w)); }
static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}
static float fbm(float2 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.03 + float2(17.1, 9.2); a *= 0.5; }
    return s;
}

// ---------- shared timeline of the "Sunrise" wave (used by both passes) ----------
constant float kWaveStart = 0.22;
constant float kWaveSpan  = 1.60;
static float waveRadius(float s, float Rmax) {
    float p = clamp((s - kWaveStart) / kWaveSpan, 0.0, 1.0);
    return Rmax * easeOut(p, 2.4);
}

static float3 palette(float t, float3 a, float3 b, float3 c) {
    t = fract(t);
    float3 col = t < 0.333 ? mix(a, b, t * 3.0) : (t < 0.666 ? mix(b, c, (t - 0.333) * 3.0) : mix(c, a, (t - 0.666) * 3.0));
    return col;
}

static float4 finish(float3 acc, float2 fragPx) {
    acc += (hash21(fragPx) - 0.5) / 255.0;
    acc = max(acc, 0.0);
    float a = clamp(max(acc.r, max(acc.g, acc.b)), 0.0, 1.0);
    return float4(min(acc, float3(a)), a);
}

// Distance travelled along the perimeter by a "racer" pixel test.
// Racer A: bottom edge (left→right) then right edge (bottom→top).
// Racer B: left edge (bottom→top) then top edge (left→right).
static float racer(float2 pt, float2 sz, float q, bool A, float trailLen) {
    float W = sz.x, H = sz.y;
    float best = 0.0;
    // segment 1
    float e1 = A ? pt.y : pt.x;                // distance to the edge
    float c1 = A ? pt.x : pt.y;                // coordinate along path
    // segment 2
    float e2 = A ? (W - pt.x) : (H - pt.y);
    float c2 = A ? (W + pt.y) : (H + pt.x);
    float segs[2] = { c1, c2 };
    float es[2] = { e1, e2 };
    for (int i = 0; i < 2; i++) {
        float c = segs[i], e = es[i];
        float behind = q - c;
        if (behind < -40.0) continue;
        float head = gauss(behind, 26.0) * gauss(e, 5.0) * 1.3 + gauss(length(float2(behind, e)), 46.0) * 0.45;
        float trail = behind > 0.0 ? exp(-behind / trailLen) * (gauss(e, 3.0) * 0.9 + exp(-e / 22.0) * 0.30) : 0.0;
        best = max(best, head + trail);
    }
    return best;
}

// ---------- Reduce Motion: soft glow only ----------
static float3 gentle(float s, float d, float diag, float3 c, float3 hi, float I) {
    float k = smoothstep(0.0, 0.35, s) * (1.0 - smoothstep(0.55, 1.4, s));
    return (hi * exp(-d / 240.0) * 0.45 + c * 0.05 * (0.6 + 0.4 * exp(-d / diag))) * k * I;
}

// ===================== SUNRISE (full-screen pass) =====================
fragment float4 fsunrise(VO in [[stage_in]], constant Uniforms& u [[buffer(0)]],
                         texture2d<float> snap [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 sz = u.sizePt;
    float2 pt = float2(in.pos.x, sz.y * u.scale - in.pos.y) / u.scale;
    float s = u.time;
    float2 dv = pt - u.origin;
    float d = length(dv);
    float2 dir = d > 0.001 ? dv / d : float2(0.7071);
    float diag = length(sz);
    float3 c = u.color.rgb, hi = u.color2.rgb, c3 = u.color3.rgb;
    float I = u.intensity;

    if (u.reduceMotion > 0.5) return finish(gentle(s, d, diag, c, hi, I), in.pos.xy);

    float3 acc = 0.0;
    float theta = atan2(dv.y, dv.x);

    // ---- 1. Ignition: white-hot core, pre-pop ring and a soft star flare
    float ign = smoothstep(0.0, 0.10, s) * (1.0 - smoothstep(0.18, 0.95, s));
    float flick = 1.0 + 0.18 * sin(s * 90.0) * (1.0 - smoothstep(0.0, 0.3, s));
    acc += (hi * gauss(d, 34.0) * 1.3 + c * exp(-d / 150.0) * 0.75 + c3 * exp(-d / 380.0) * 0.25) * ign * flick;
    float popR = 260.0 * easeOut(clamp(s / 0.45, 0.0, 1.0), 3.0);
    acc += hi * gauss(d - popR, 3.0 + popR * 0.02) * 0.55 * (1.0 - smoothstep(0.15, 0.45, s)) * smoothstep(0.0, 0.03, s);
    // diagonal star streak (45°) from the port
    float perp = abs(dv.x - dv.y) * 0.7071;
    acc += hi * gauss(perp, 1.6) * exp(-d / 260.0) * 0.8 * ign;

    // ---- 2. Edge racers: light shoots along the screen frame and meets at the opposite corner
    float rp = clamp((s - 0.05) / 0.95, 0.0, 1.0);
    float q = (sz.x + sz.y) * easeOut(rp, 1.6);
    float racK = smoothstep(0.05, 0.12, s) * (1.0 - smoothstep(1.15, 1.6, s));
    float rr = racer(pt, sz, q, true, 260.0) + racer(pt, sz, q, false, 260.0);
    acc += mix(c, hi, 0.25) * rr * racK * 1.0;
    // meeting flash at top-right
    float meet = gauss(s - 1.0, 0.12);
    acc += hi * exp(-length(pt - sz) / 140.0) * meet * 0.65;

    // ---- 3. The shockwave: liquid, chromatic crest + aurora wake
    float Rmax = diag + 320.0;
    float p = clamp((s - kWaveStart) / kWaveSpan, 0.0, 1.0);
    float R = waveRadius(s, Rmax);
    float w = 12.0 + 0.075 * R;
    float wob = (fbm(float2(theta * 5.5, s * 1.4 + 3.0)) - 0.5) * (4.0 + 0.05 * R);
    float x = d - (R + wob);
    float A = smoothstep(0.0, 0.04, p) * (1.0 - 0.40 * p * p) * (1.0 - smoothstep(0.90, 1.0, p));

    float ca = 2.5 + 0.010 * R;                    // chromatic split
    float3 fr;
    for (int k = 0; k < 3; k++) {
        float xk = x + float(k - 1) * ca;
        fr[k] = xk > 0.0 ? gauss(xk, w * 0.24) : gauss(xk, w * 0.50);
    }
    float core = gauss(x, 1.3 + 0.004 * R);
    float3 crest = float3(fr.r * 0.70, fr.g * 0.92, fr.b) * mix(float3(1.0), c * 1.4, 0.35) * 0.62
                 + hi * min(fr.r, min(fr.g, fr.b)) * 0.25 + float3(1.0) * core * 0.55;
    acc += crest * A * I;

    // aurora wake inside the crest
    if (x < 0.0 && A > 0.0) {
        float wake = exp(x / (w * 3.2)) * smoothstep(0.0, -w * 0.6, x);
        float n1 = fbm(float2(theta * 3.2 + s * 0.35, d * 0.0035 - s * 0.9));
        float n2 = fbm(float2(theta * 7.0 - s * 0.2, d * 0.006 + 4.0));
        float bands = smoothstep(0.35, 0.85, n1) * (0.55 + 0.45 * n2);
        float3 aur = mix(c, c3, smoothstep(0.3, 0.8, n2));
        acc += aur * bands * wake * 0.42 * A * I;
    }

    // trailing ripples
    for (int i = 0; i < 2; i++) {
        float delay = i == 0 ? 0.16 : 0.32;
        float amp   = i == 0 ? 0.40 : 0.20;
        float Ri = waveRadius(s - delay, Rmax);
        float pi_ = clamp((s - kWaveStart - delay) / kWaveSpan, 0.0, 1.0);
        float wi = 2.0 + 0.018 * Ri;
        float Ai = smoothstep(0.0, 0.05, pi_) * (1.0 - 0.5 * pi_) * (1.0 - smoothstep(0.9, 1.0, pi_));
        acc += mix(c, hi, 0.4) * gauss(d - Ri - wob * 0.6, wi) * amp * Ai * I;
    }

    // ---- 4. Frame glow: the screen border comes alive (saturated, Siri-like) …
    float3 vio = mix(c3, float3(0.85, 0.35, 1.0), 0.55);
    float de = min(min(pt.x, pt.y), min(sz.x - pt.x, sz.y - pt.y));
    float2 cc = pt - sz * 0.5;
    float ang = atan2(cc.y, cc.x) / 6.28318;
    float a2 = ang * 6.28318;
    float2 ring2 = float2(cos(a2), sin(a2));
    float thick = 36.0 + 12.0 * sin(s * 3.2 + a2 * 3.0) + 18.0 * fbm(ring2 * 2.2 + float2(s * 0.9, -s * 0.6));
    float3 fcol = palette(ang + s * 0.28, c, c3, vio);
    // … then drains back along the frame into the MagSafe port
    float pc = pt.x + pt.y;                                   // path length from the port along the frame
    float dp = clamp((s - 1.95) / 0.70, 0.0, 1.0);
    float Dp = (sz.x + sz.y + 120.0) * (1.0 - easeInOut(dp));
    float keep = smoothstep(Dp + 30.0, Dp - 90.0, pc);
    float frameK = smoothstep(0.90, 1.30, s) * keep;
    float sumE = exp(-pt.x / thick) + exp(-pt.y / thick) + exp(-(sz.x - pt.x) / thick) + exp(-(sz.y - pt.y) / thick);
    float sumL = gauss(pt.x, 2.5) + gauss(pt.y, 2.5) + gauss(sz.x - pt.x, 2.5) + gauss(sz.y - pt.y, 2.5);
    float edge = min(sumE, 1.25) * 0.80 + min(sumL, 1.0) * 0.50;
    acc += fcol * edge * frameK * I;
    float headK = smoothstep(0.0, 0.06, dp) * (1.0 - smoothstep(0.92, 1.0, dp));
    acc += mix(c, hi, 0.5) * gauss(pc - Dp, 70.0) * (exp(-de / 26.0) + gauss(de, 3.0)) * 1.1 * headK * I;

    // ---- 5. Breath (tinted, so it reads on light backgrounds too)
    float bp = clamp((s - 1.55) / 1.0, 0.0, 1.0);
    float breath = sin(3.14159 * bp); breath *= breath;
    acc += mix(c, c3, 0.3) * 0.10 * breath * (0.5 + 0.5 * exp(-d / (diag * 0.5))) * I;

    // ---- 6. Absorption: the energy lands in the port, one last satisfying pulse
    float absorb = gauss(s - 2.68, 0.08) + 0.45 * gauss(s - 2.72, 0.30);
    acc += (hi * gauss(d, 34.0) * 1.2 + c * exp(-d / 150.0) * 0.85 + c3 * exp(-d / 420.0) * 0.25) * absorb * I;
    float popR2 = 520.0 * easeOut(clamp((s - 2.66) / 0.55, 0.0, 1.0), 2.5);
    float popK = smoothstep(2.66, 2.70, s) * (1.0 - smoothstep(2.85, 3.25, s));
    acc += mix(c, hi, 0.4) * gauss(d - popR2, 4.0 + popR2 * 0.03) * 0.55 * popK * I;

    acc *= 1.0 - smoothstep(2.95, 3.30, s);

    // ---- 6. Refraction of the real screen content under the crest
    if (u.hasCapture > 0.5 && A > 0.0) {
        float ww = w * 0.75;
        float bulge = (x / ww) * gauss(x, ww);            // derivative-like lens profile
        float strength = (8.0 + 0.010 * R) * A * I;
        float m = gauss(x, ww * 1.9) * A;
        if (m > 0.004) {
            float2 off = -dir * bulge * strength;
            float2 uvG = float2(pt.x + off.x, pt.y + off.y) / sz;
            float2 uvR = float2(pt.x + off.x * 1.28, pt.y + off.y * 1.28) / sz;
            float2 uvB = float2(pt.x + off.x * 0.72, pt.y + off.y * 0.72) / sz;
            float3 content = float3(snap.sample(smp, float2(uvR.x, 1.0 - uvR.y)).r,
                                    snap.sample(smp, float2(uvG.x, 1.0 - uvG.y)).g,
                                    snap.sample(smp, float2(uvB.x, 1.0 - uvB.y)).b);
            float lift = 1.0 + 0.10 * gauss(x, ww) * A;   // glassy brightening
            acc = max(acc, 0.0);
            float la = clamp(max(acc.r, max(acc.g, acc.b)), 0.0, 1.0);
            float a = clamp(m + la, 0.0, 1.0);
            float3 rgb = min(content * lift * m + acc, float3(a));
            return float4(rgb, a);
        }
    }
    return finish(acc, in.pos.xy);
}


// ===================== BREATH: calm, clear, satisfying =====================
constant float kRingR = 150.0;      // keep in sync with ChargeHUD.ringRadius
constant float kDiscR = 134.0;
constant float kStroke = 11.0;

static float2 bez(float2 a, float2 b, float2 c, float t) { float u = 1.0 - t; return u * u * a + 2.0 * u * t * b + t * t * c; }

fragment float4 fcharge(VO in [[stage_in]], constant Uniforms& u [[buffer(0)]],
                        texture2d<float> snap [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 sz = u.sizePt;
    float2 pt = float2(in.pos.x, sz.y * u.scale - in.pos.y) / u.scale;
    float s = u.time;
    float3 c = u.color.rgb, hi = u.color2.rgb, c3 = u.color3.rgb;
    float I = u.intensity;
    float diag = length(sz);
    float2 C = sz * 0.5;
    float2 dc = pt - C;
    float rc = length(dc);
    float d = length(pt - u.origin);

    if (u.reduceMotion > 0.5) return finish(gentle(s, d, diag, c, hi, I), in.pos.xy);

    float scale = u.hud.y, ringA = u.hud.z, fill = u.hud.w;
    float R = kRingR * scale;
    float3 L = 0.0;          // light (additive)
    float dim = 0.0;         // darkening layer alpha

    // ---- (no closing wave: everything simply fades out together)
    float lifted = 0.0;

    // ---- 1. dim the room (vignette: deeper at the edges)
    float dimIn = smoothstep(0.03, 0.45, s);
    dim = dimIn * (0.18 + 0.24 * smoothstep(0.0, diag * 0.55, rc)) * (1.0 - lifted) * (1.0 - smoothstep(2.00, 2.55, s)) * I;

    // ---- 2. soft spark at the port
    float sp = smoothstep(0.0, 0.15, s) * (1.0 - smoothstep(0.30, 0.80, s));
    L += (hi * gauss(d, 26.0) * 0.9 + c * exp(-d / 120.0) * 0.5) * sp;

    // ---- 3. a drop of light flows from the port to the centre
    float2 P0 = u.origin, P2 = C, P1 = float2(C.x * 0.22, C.y * 1.05);
    float th = easeInOut(clamp((s - 0.12) / 0.50, 0.0, 1.0));
    float cometK = smoothstep(0.12, 0.18, s) * (1.0 - smoothstep(0.58, 0.68, s));
    if (cometK > 0.0) {
        float2 H = bez(P0, P1, P2, th);
        float dh = length(pt - H);
        L += (hi * gauss(dh, 9.0) * 1.1 + c * exp(-dh / 38.0) * 0.60 + c3 * exp(-dh / 120.0) * 0.20) * cometK;
        for (int k = 1; k < 26; k++) {
            float tk = th - float(k) * 0.011;
            if (tk <= 0.0) break;
            float2 B = bez(P0, P1, P2, tk);
            float db = length(pt - B);
            float fall = pow(1.0 - float(k) / 26.0, 1.6);
            L += c * gauss(db, 3.6 + float(k) * 0.22) * fall * 0.60 * cometK;
        }
    }
    // landing glow
    L += (hi * gauss(rc, 40.0) * 0.6 + c * exp(-rc / 140.0) * 0.45) * gauss(s - 0.64, 0.08);

    // ---- 4. glass disc + ring track + filling arc
    if (ringA > 0.001) {
        float disc = smoothstep(kDiscR * scale + 1.0, kDiscR * scale - 1.0, rc) * ringA;
        dim = dim + (1.0 - dim) * 0.42 * disc;
        L += float3(1.0) * 0.05 * disc * smoothstep(-kDiscR, kDiscR, dc.y);
        float ringD = abs(rc - R);
        float track = smoothstep(kStroke * 0.5 + 0.8, kStroke * 0.5 - 0.8, ringD);
        L += float3(1.0) * 0.13 * track * ringA;
        dim = dim + (1.0 - dim) * 0.25 * track * ringA;

        // angle from 12 o'clock, clockwise, 0…1
        float a01 = fract(atan2(dc.x, dc.y) / 6.28318 + 1.0);
        float circ = 6.28318 * R;
        float arc = smoothstep(-0.8, 0.8, (fill - a01) * circ) * track;
        float2 headDir = float2(sin(fill * 6.28318), cos(fill * 6.28318));
        float2 Hp = C + headDir * R;
        float dHead = length(pt - Hp);
        float cap = smoothstep(kStroke * 0.5 + 0.8, kStroke * 0.5 - 0.8, dHead);
        float cap0 = smoothstep(kStroke * 0.5 + 0.8, kStroke * 0.5 - 0.8, length(pt - (C + float2(0.0, R))));
        arc = max(arc, max(cap, cap0) * step(0.002, fill));
        float3 arcCol = mix(c3, c, smoothstep(0.0, max(fill, 0.01), a01)) ;
        arcCol = mix(arcCol, hi, 0.15);
        L += arcCol * arc * 1.05 * ringA;
        dim = dim + (1.0 - dim) * arc * ringA * 0.6;
        // glow under the arc
        float aS = a01 > (fill + 1.0) * 0.5 ? a01 - 1.0 : a01;      // signed, continuous across 12 o'clock
        float inArc = smoothstep(-22.0, 4.0, aS * circ) * smoothstep(-22.0, 4.0, (fill - aS) * circ);
        L += c * exp(-ringD / 14.0) * 0.32 * inArc * ringA * step(0.002, fill);
        // bright head while filling
        float filling = smoothstep(0.65, 0.75, s) * (1.0 - smoothstep(1.30, 1.55, s));
        L += (hi * gauss(dHead, 5.0) * 0.9 + c * exp(-dHead / 20.0) * 0.55) * filling * ringA;

        // completion pulse
        float pulse = gauss(s - 1.45, 0.11);
        L += (c * exp(-ringD / 16.0) * 0.9 + hi * arc * 0.5) * pulse * ringA;
    }

    L *= 1.0 - smoothstep(2.00, 2.55, s);
    L = max(L, 0.0) + (hash21(in.pos.xy) - 0.5) / 255.0;
    float la = clamp(max(L.r, max(L.g, L.b)), 0.0, 1.0);

    float a = clamp(dim + la * (1.0 - dim), 0.0, 1.0);
    return float4(min(L, float3(a)), a);
}


// ===================== BATTERY (the default style) — flat, modern =====================
// Points, bottom-left origin. Keep in sync with JellyTimeline / JellyHUD in Swift.
constant float kBX = 112.0;                   // battery centre x (left, next to the MagSafe port)
constant float kBBottom = 58.0;               // lifted a little off the bottom edge
constant float2 kBHalf = float2(50.0, 128.0); // 100 × 256 body (+ cap ≈ quarter of the screen)
constant float kBRad = 11.0;               // modest corners: a battery, not a phone
constant float kJStroke = 2.0;                 // white outline
constant float kInset = 5.0;                  // outline + gap, like the system battery glyph
constant float2 kTubeA = float2(-10.0, 4.0);  // the port, at the left edge
constant float kTubeW = 1.6;                  // half width of the tube line
constant float kJetR = 2.4;
constant float kG = 2400.0;
constant float kFillT = 0.28;                 // jelly enters the tube
constant float kTravel = 0.10;
constant float kStart = 0.03;                 // the fountain starts
constant float kEnd = 1.35;                   // and stops

static float sdRoundBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
static float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}
static float sdSeg(float2 p, float2 a, float2 b, thread float& h) {
    float2 pa = p - a, ba = b - a;
    h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
    return length(pa - ba * h);
}

static float jetOn(float s) { return smoothstep(kStart, kStart + 0.10, s) * (1.0 - smoothstep(kEnd, kEnd + 0.15, s)); }

fragment float4 fjelly(VO in [[stage_in]], constant Uniforms& u [[buffer(0)]],
                       texture2d<float> dens [[texture(0)]]) {
    float2 sz = u.sizePt;
    float2 pt = float2(in.pos.x, sz.y * u.scale - in.pos.y) / u.scale;
    float s = u.time;
    // Apple's systemGreen (dark appearance #30D158) — the colour of the charging battery in the menu bar.
    // Kept flat and calm: a slightly deeper tone at the bottom, a soft lift where the water moves.
    // u.color3.w = 1 in light appearance. systemGreen is #30D158 (dark) / #34C759 (light).
    bool lightUI = u.color3.w > 0.5;
    float3 c = lightUI ? float3(0.204, 0.780, 0.349) : float3(0.188, 0.820, 0.345);
    float3 hi = mix(c, float3(1.0), 0.45), c3 = c * 0.80;
    // frame + terminal in the label colour at partial opacity (like the system battery glyph),
    // the body a light/dark frosted glass, and a thin rim of the opposite tone so it reads on any wallpaper
    float3 frameCol = lightUI ? float3(0.0) : float3(1.0);
    float  frameA   = lightUI ? 0.55 : 0.62;
    float3 bodyCol  = lightUI ? float3(1.0) : float3(0.0);
    float  bodyA    = lightUI ? 0.50 : 0.30;
    float3 rimCol   = lightUI ? float3(1.0) : float3(0.0);
    float  rimA     = lightUI ? 0.60 : 0.55;
    float I = u.intensity;
    float diag = length(sz);
    float d0 = length(pt - u.origin);
    if (u.reduceMotion > 0.5) return finish(gentle(s, d0, diag, c, hi, I), in.pos.xy);

    float yOff = u.hud.y, appear = u.hud.z, fill = u.hud.w;
    float fadeAll = 1.0 - smoothstep(3.5, 3.95, s);

    float cy = kBBottom + kBHalf.y + yOff;
    float2 bc = float2(kBX, cy);
    float2 bp = pt - bc;
    float2 liqHalf = kBHalf - kInset;

    float inBot = cy - liqHalf.y;

    float dOut = sdRoundBox(bp, kBHalf, kBRad);

    // a faint, flat scrim behind the battery so it reads on light wallpapers
    float A = 0.0;
    float3 L = 0.0;
    if (pt.x > kBX + kBHalf.x + 44.0 || pt.y > cy + kBHalf.y + 44.0) return float4(0.0, 0.0, 0.0, clamp(A, 0.0, 1.0));

    // ---- frosted body
    float body = smoothstep(0.6, -0.6, dOut) * appear;
    L = L * (1.0 - bodyA * body) + bodyCol * bodyA * body; A = A + (1.0 - A) * bodyA * body;

    // ---- jelly: the simulated fluid's density field, thresholded (flat colour, soft vertical gradient)
    float dLiq = sdRoundBox(bp, liqHalf, kBRad - kInset);
    if (dLiq < 12.0) {
        constexpr sampler ls(filter::linear, address::clamp_to_zero);
        float2 uv = float2((bp.x + kBHalf.x) / (2.0 * kBHalf.x), 1.0 - (bp.y + kBHalf.y) / (2.0 * kBHalf.y));
        float4 D = dens.sample(ls, uv);
        const float T = 1.30;
        float F = D.r;
        float fw = max(fwidth(F), 1e-4);
        float ePt = (F - T) / fw / u.scale;                       // ≈ points inside the surface
        float cover = smoothstep(-0.6, 0.6, ePt) * smoothstep(0.6, -0.6, dLiq) * fadeAll;
        if (cover > 0.0) {
            float hgt = clamp((pt.y - inBot) / (2.0 * liqHalf.y), 0.0, 1.0);
            float3 col = mix(c3, c, smoothstep(0.0, 0.9, hgt));
            float spd = clamp(D.g / max(F, 1e-3), 0.0, 1.0);
            col = mix(col, mix(c, hi, 0.40), smoothstep(0.15, 0.8, spd) * 0.30);   // moving water is a touch lighter
            col = mix(col, mix(c, hi, 0.55), smoothstep(1.6, 0.4, ePt) * 0.30);     // faint skin line on every edge
            // u.color2.w = liquid opacity (1 = solid). The rim of the water stays nearly solid so the level
            // still reads crisply even when the body of the water lets the wallpaper show through.
            float op = clamp(u.color2.w, 0.0, 1.0);
            float a = cover * mix(op, 1.0, smoothstep(1.8, 0.3, ePt) * 0.75);
            L = L * (1.0 - a) + col * a;
            A = A + (1.0 - A) * a;
        }
    }
    // ---- crisp white outline + cap
    float stroke = smoothstep(kJStroke * 0.5 + 0.6, kJStroke * 0.5 - 0.6, abs(dOut + kJStroke * 0.5)) * appear * frameA;
    // the + terminal: wide, solid, sitting right on the lid
    float capD = sdRoundBox(pt - float2(kBX, cy + kBHalf.y + 4.0), float2(19.0, 6.0), 3.0);
    capD = max(capD, -(pt.y - (cy + kBHalf.y + 1.0)));
    float cap = smoothstep(0.6, -0.6, capD) * appear * frameA;
    // a thin dark rim around the white frame and terminal, so they read on light wallpapers too
    float dU = min(dOut, capD);
    float rim = smoothstep(2.2, 0.4, dU) * smoothstep(-4.5, -2.8, dU) * appear * rimA;   // a band hugging the frame only
    L = L * (1.0 - rim) + rimCol * rim; A = A + (1.0 - A) * rim;
    float w = max(stroke, cap);
    L = L * (1.0 - w) + frameCol * w; A = A + (1.0 - A) * w;

    L += (hash21(in.pos.xy) - 0.5) / 255.0;
    L = max(L, 0.0);
    A = clamp(max(A, max(L.r, max(L.g, L.b))), 0.0, 1.0);
    return float4(min(L, float3(A)), A);
}


// ===================== jelly fluid splats (density texture) =====================
struct SplatOut { float4 pos [[position]]; float2 q; float sp; };
constant float kSplatR = 5.8;
vertex SplatOut vsplat(uint vid [[vertex_id]], uint iid [[instance_id]],
                       const device float4* P [[buffer(0)]], constant float4& R [[buffer(1)]]) {
    const float2 cs[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
    float2 c = cs[vid];
    float4 p = P[iid];
    float2 lp = p.xy + c * kSplatR;
    SplatOut o;
    o.pos = float4((lp - R.xy) / R.zw * 2.0 - 1.0, 0.0, 1.0);
    o.q = c; o.sp = p.z;
    return o;
}
fragment float4 fsplat(SplatOut in [[stage_in]]) {
    float r2 = dot(in.q, in.q);
    if (r2 >= 1.0) discard_fragment();
    float f = (1.0 - r2) * (1.0 - r2);
    return float4(f, f * in.sp, 0.0, 0.0);
}

// ===================== particles (instanced quads, additive) =====================
struct PO { float4 pos [[position]]; float2 uv; float4 col; };

vertex PO vparticle(uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms& u [[buffer(0)]]) {
    float2 corners[6] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,-1), float2(1,1), float2(-1,1) };
    float2 cr = corners[vid];
    float s = u.time;
    float2 sz = u.sizePt;
    float diag = length(sz);
    float Rmax = diag + 320.0;
    float n = float(iid);
    float h1 = hash11(n * 1.13 + 0.1), h2 = hash11(n * 2.71 + 3.3), h3 = hash11(n * 5.37 + 7.7), h4 = hash11(n * 0.61 + 11.9);
    float2 pos; float alpha; float size; float3 col;
    float3 c = u.color.rgb, hi = u.color2.rgb, c3 = u.color3.rgb;

    if (u.hud.x > 1.5) {
        // motes: a few specks of light drift in and are absorbed by the ring
        float t0 = 0.60 + h3 * 0.70;
        float prog = clamp((s - t0) / (0.6 + 0.3 * h1), 0.0, 1.0);
        float2 C = sz * 0.5;
        float ang0 = h1 * 6.28318;
        float2 start = C + float2(cos(ang0), sin(ang0)) * (230.0 + h2 * 230.0);
        float tang = h2 * 6.28318;
        float2 target = C + float2(cos(ang0 + 0.6), sin(ang0 + 0.6)) * 150.0;
        float e = prog * prog * (3.0 - 2.0 * prog);
        pos = mix(start, target, e) + float2(-sin(ang0), cos(ang0)) * sin(e * 3.14159) * 40.0 * (h3 - 0.5);
        alpha = smoothstep(0.0, 0.15, prog) * (1.0 - smoothstep(0.80, 1.0, prog)) * step(t0, s) * 0.85;
        size = 1.0 + 1.6 * h2;
        col = mix(c, hi, 0.4 * h3);
        (void)tang;
    } else if (h4 < 0.80) {
        // crest riders: launched with the wave, slowly fall behind it and drift
        float th = -0.06 + h1 * 1.69;
        float lag = 0.02 + h2 * 0.30;
        float R = waveRadius(s - lag, Rmax) * (0.93 + 0.07 * h3);
        float drift = (s - kWaveStart) * (8.0 + 30.0 * h3);
        float2 radial = float2(cos(th), sin(th));
        float2 tang = float2(-radial.y, radial.x);
        pos = u.origin + radial * R + tang * sin(s * (1.5 + 2.0 * h2) + h1 * 30.0) * drift * 0.6 + float2(0.0, drift * 0.5);
        float born = smoothstep(kWaveStart + lag, kWaveStart + lag + 0.08, s);
        float die = 1.0 - smoothstep(1.05 + h3 * 0.7, 1.55 + h3 * 0.9, s);
        float tw = 0.35 + 0.65 * pow(0.5 + 0.5 * sin(s * (10.0 + 26.0 * h1) + h2 * 60.0), 2.0);
        alpha = born * die * tw;
        size = 0.8 + 2.2 * pow(h2, 3.0);
        col = mix(c, c3, h3 * 0.6);
    } else {
        // embers: ballistic burst out of the port during ignition, floating up and fading
        float t0 = 0.02 + h1 * 0.30;
        float t = max(s - t0, 0.0);
        float th = 0.03 + h2 * 1.50;
        float sp = 260.0 + 900.0 * h3 * h3;
        float k = 1.6 + 1.2 * h1;
        float2 v = float2(cos(th), sin(th)) * sp;
        pos = u.origin + v * (1.0 - exp(-k * t)) / k + float2(sin(t * 3.0 + h2 * 20.0) * 18.0 * t, 40.0 * t * t);
        alpha = smoothstep(t0, t0 + 0.04, s) * (1.0 - smoothstep(0.7 + h3 * 0.8, 1.3 + h3 * 1.2, s));
        alpha *= 0.55 + 0.45 * sin(s * (14.0 + 20.0 * h2) + h1 * 40.0);
        size = 1.0 + 2.6 * h1 * h1;
        col = mix(c, hi, h2 * 0.3);
    }
    alpha *= u.intensity * (1.0 - smoothstep(2.95, 3.30, s));
    float quad = size * 5.0;                           // quad covers the soft halo too
    float2 p = pos + cr * quad;
    float2 ndc = p / sz * 2.0 - 1.0;
    PO o;
    o.pos = float4(ndc, 0.0, 1.0);
    o.uv = cr * 5.0;                                   // in units of "size"
    o.col = float4(col, max(alpha, 0.0));
    if (u.reduceMotion > 0.5) o.pos = float4(2.0, 2.0, 0.0, 1.0);
    return o;
}

fragment float4 fparticle(PO in [[stage_in]]) {
    float r = length(in.uv);
    float core = exp(-r * r * 3.0);
    float g = core + 0.35 * exp(-r * r * 0.6) + 0.08 * exp(-r * 0.9);
    float a = g * in.col.a;
    float3 rgb = mix(in.col.rgb, float3(1.0), core * 0.8);
    return float4(rgb * a, a);
}
"""
