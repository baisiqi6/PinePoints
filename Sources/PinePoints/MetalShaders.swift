enum MetalShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Instance {
        float4 rect;
        float4 basis;
        float4 parameters;
        float4 color;
    };

    struct Uniforms {
        float2 viewport;
        float2 padding;
        float4 exclusion;
    };

    struct Varying {
        float4 position [[position]];
        float2 point;
        float2 uv;
        float2 local;
        float4 data [[flat]];
        float4 color [[flat]];
        uint kind [[flat]];
        float adornment [[flat]];
    };

    vertex Varying quadVertex(uint vertexID [[vertex_id]], uint index [[instance_id]],
                              const device Instance *instances [[buffer(0)]],
                              constant Uniforms &uniforms [[buffer(1)]]) {
        Instance item = instances[index];
        float2 uv = float2(float(vertexID & 1u), float((vertexID >> 1u) & 1u));
        float2 local = (uv - 0.5) * item.rect.zw;
        float2 rotated = float2(item.basis.x * local.x - item.basis.y * local.y,
                                item.basis.y * local.x + item.basis.x * local.y);
        float2 point = item.rect.xy + rotated;
        Varying out;
        out.position = float4(2.0 * point / uniforms.viewport - 1.0, 0, 1);
        out.point = point;
        out.uv = uv;
        out.local = local;
        out.data = item.parameters;
        out.color = item.color;
        out.kind = uint(item.basis.z);
        out.adornment = item.basis.w;
        return out;
    }

    bool excluded(float2 point, constant Uniforms &uniforms) {
        return all(point >= uniforms.exclusion.xy) && all(point <= uniforms.exclusion.zw);
    }

    half4 premultiplied(float3 rgb, float alpha) {
        return half4(float4(rgb * alpha, alpha));
    }

    fragment half4 spriteFragment(Varying in [[stage_in]], constant Uniforms &uniforms [[buffer(0)]],
                                  texture2d<half> atlas [[texture(0)]]) {
        if (excluded(in.point, uniforms)) { discard_fragment(); }
        constexpr sampler filtering(coord::normalized, address::clamp_to_edge, filter::linear);
        float fade = in.adornment * smoothstep(0.65, 0.88, in.uv.y);
        return atlas.sample(filtering, in.data.xy + in.uv * in.data.zw) * half(in.color.a * (1.0 - fade));
    }

    float band(float distance, float radius, float width, float aa) {
        return 1.0 - smoothstep(max(0.0, width - aa), width + aa, abs(distance - radius));
    }

    float roundedBox(float2 p, float2 halfSize, float radius) {
        float2 q = abs(p) - halfSize + float2(radius);
        return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
    }

    fragment half4 shapeFragment(Varying in [[stage_in]], constant Uniforms &uniforms [[buffer(0)]],
                                 const device float *snow [[buffer(1)]]) {
        if (excluded(in.point, uniforms)) { discard_fragment(); }
        float2 p = in.local;
        float4 d = in.data;
        float3 rgb = in.color.rgb;
        float coverage = 0.0;
        float aa = 0.62;
        switch (in.kind) {
        case 0: { // Warm locator and click rings.
            float radius = length(p);
            coverage = max(0.33 * band(radius, d.x, d.y + 1.1, aa), band(radius, d.x, d.y, aa));
            rgb = mix(rgb, float3(1.0, 0.96, 0.81), band(radius, d.x, 0.45, aa));
            break;
        }
        case 1: { // Tapered comet tails and polar rays.
            float along = in.uv.x;
            float taper = mix(d.y, d.z, along);
            float core = 1.0 - smoothstep(max(0.0, taper - aa), taper + aa, abs(p.y));
            coverage = core * pow(max(0.0, 1.0 - along), d.x);
            break;
        }
        case 2: { // Back of the glass sphere, behind the tree and snow.
            float radius = length(p);
            float inside = 1.0 - smoothstep(d.x - 0.8, d.x + 0.5, radius);
            float lower = smoothstep(-0.18, 0.94, -p.y / d.x);
            coverage = inside * (0.065 + 0.12 * lower + 0.055 * pow(saturate(radius / d.x), 3.0));
            rgb = mix(float3(0.37, 0.63, 0.77), float3(0.065, 0.15, 0.24), lower);
            break;
        }
        case 3: { // Screen-sized spotlight. Radius grows as the dimming dissolves.
            float distance = length(in.point - d.xy);
            float warm = (1.0 - smoothstep(d.z * 0.38, d.z, distance)) * 0.075 * d.w;
            float dark = smoothstep(d.z * 0.50, d.z * 1.23, distance) * 0.12;
            return premultiplied(float3(1.0, 0.71, 0.36), warm * in.color.a)
                + premultiplied(float3(0.015, 0.025, 0.06), dark * in.color.a);
        }
        case 4: { // Edge wash points back toward the display holding the cursor.
            float along = in.uv.x;
            coverage = pow(1.0 - along, 2.5) * pow(1.0 - abs(2.0 * in.uv.y - 1.0), 1.2);
            break;
        }
        case 5: { // Quadratic snowbank profile through the center of each depth sample.
            int count = int(d.y);
            float x = clamp(in.uv.x * float(count), 0.0, float(count) - 0.0001);
            int cell = int(x);
            float middle = snow[cell];
            if (middle <= 0.022) { discard_fragment(); }
            float before = cell > 0 ? snow[cell - 1] : 0.0;
            float after = cell + 1 < count ? snow[cell + 1] : 0.0;
            float left = before > 0.022 ? (before + middle) * 0.5 : 0.0;
            float right = after > 0.022 ? (after + middle) * 0.5 : 0.0;
            float t = fract(x);
            float height = mix(mix(left, middle, t), mix(middle, right, t), t);
            float y = in.point.y - d.x;
            float top = y - height;
            float edge = d.z;
            float fill = (1.0 - smoothstep(-edge, edge, top)) * smoothstep(-edge, edge, y);
            float stroke = band(top, 0.0, edge * 0.52, edge * 0.65) * smoothstep(0.01, edge, height);
            coverage = max(0.95 * fill, 0.43 * stroke);
            rgb = mix(float3(0.91, 0.97, 1.0), float3(0.30, 0.54, 0.69), stroke * 0.56);
            break;
        }
        case 6: { // Upright flame. Irregular tip motion leaves the root pinned to the wick.
            float2 uv = in.uv * 2.0 - 1.0;
            float y = in.uv.y;
            float sway = y * y * (d.x * 0.72 + sin(d.y * 7.7) * 0.11 + sin(d.y * 13.1 + 0.6) * 0.048);
            float x = uv.x - sway;
            float width = 2.28 * pow(max(0.0, 1.0 - y), 1.45) * sqrt(y);
            float silhouette = max(abs(x) - width, max(0.045 - y, y - 0.95));
            coverage = 1.0 - smoothstep(-0.07, 0.075, silhouette);
            float core = saturate(1.35 - abs(x) * 2.6 - abs(y - 0.25) * 2.2);
            rgb = mix(float3(1.0, 0.42, 0.06), float3(1.0, 0.98, 0.65), core);
            float outline = smoothstep(-0.21, 0.035, silhouette) * d.z;
            rgb = mix(rgb, float3(0.53, 0.15, 0.025), outline);
            break;
        }
        case 7: { // Rounded white snow over a thin blue shadow contour.
            float2 uv = in.uv * 2.0 - 1.0;
            float crown = 0.89 - 1.16 * uv.x * uv.x + 0.07 * cos(uv.x * 11.0);
            float edge = max(abs(uv.x) - 0.95, max(uv.y - crown, -uv.y - 0.78));
            coverage = 1.0 - smoothstep(-0.13, 0.08, edge);
            float inset = 1.0 - smoothstep(-0.28, -0.05, edge);
            rgb = mix(float3(0.20, 0.43, 0.58), mix(rgb, float3(1.0), saturate(0.67 + uv.y)), inset);
            break;
        }
        case 8: { // Ember and diffuse puffs of smoke.
            float radius = length(in.uv * 2.0 - 1.0);
            coverage = pow(max(0.0, 1.0 - radius), d.x);
            break;
        }
        case 9: { // Precise text beam with bright inner edge and dark outer keyline.
            float s = d.z;
            float halfHeight = d.y * 0.5;
            float shaft = roundedBox(p, float2(d.x * 0.5, halfHeight - 0.32 * s), 0.36 * s);
            float end;
            if (d.w == 0.0) { // Warm gold, shallow curved candle holder.
                float x = p.x / (2.70 * s);
                float curve = 0.85 * s * (1.0 - min(1.0, x * x));
                float2 cup = float2(p.x, p.y + halfHeight - 1.02 * s + curve);
                end = roundedBox(cup, float2(2.70, 0.71) * s, 0.55 * s);
            } else {
                float2 serif = float2(p.x, abs(p.y) - halfHeight + 0.66 * s);
                end = roundedBox(serif, float2(d.w == 2.0 ? 2.15 : 2.30, 0.62) * s, 0.44 * s);
            }
            float edge = min(shaft, end);
            float pixel = clamp(fwidth(edge) * 0.5, 0.08, 0.58);
            coverage = 1.0 - smoothstep(-pixel, pixel, edge);
            if (d.w == 0.0 && end < shaft) { rgb = float3(1.0, 0.70, 0.29); }
            float3 keyline = mix(rgb * 0.27, float3(0.06, 0.075, 0.09), 0.50);
            float outline = smoothstep(-0.46 * s - pixel, -0.21 * s + pixel, edge);
            float highlight = (1.0 - smoothstep(0.10 * s, 0.55 * s, abs(p.x + 0.24 * s)));
            rgb = mix(mix(rgb, float3(1.0, 0.98, 0.92), highlight * 0.78), keyline, outline);
            break;
        }
        case 10: { // Front glass. The rim's width is in physical pixels.
            float radius = length(p);
            float pixel = d.y;
            float edge = 1.0 - smoothstep(d.x - pixel * 0.5, d.x + pixel * 0.5, radius);
            float fresnel = pow(saturate(radius / d.x), 3.0);
            float rim = edge * fresnel * smoothstep(d.x - 3.0 * pixel, d.x - 1.5 * pixel, radius);
            float sheen = band(radius, d.x - 5.0 * pixel, 1.15 * pixel, 0.7 * pixel);
            if (sheen > 0.0) {
                float2 upperLeft = float2(-0.65, 0.76);
                float angle = atan2(upperLeft.x * p.y - upperLeft.y * p.x, dot(upperLeft, p));
                float along = (angle + 1.0472) / 2.0944;
                sheen *= smoothstep(0.0, 0.13, along) * (1.0 - smoothstep(0.13, 1.0, along));
            }
            coverage = max(0.38 * sheen, 0.30 * rim + 0.027 * edge * fresnel);
            rgb = mix(float3(0.72, 0.90, 1.0), float3(1.0), max(sheen, 0.5 * rim));
            break;
        }
        }
        return premultiplied(rgb, saturate(coverage * in.color.a));
    }
    """
}
