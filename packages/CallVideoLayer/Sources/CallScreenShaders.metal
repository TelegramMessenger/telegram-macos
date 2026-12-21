#include <metal_stdlib>

using namespace metal;

struct Rectangle {
    float2 origin;
    float2 size;
};

constant static float2 quadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

struct QuadVertexOut {
    float4 position [[position]];
    float2 uv;
};

half4 rgb2hsv(half4 c) {
    half4 K = half4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
    half4 p = mix(half4(c.bg, K.wz), half4(c.gb, K.xy), step(c.b, c.g));
    half4 q = mix(half4(p.xyw, c.r), half4(c.r, p.yzx), step(p.x, c.r));

    float d = q.x - min(q.w, q.y);
    float e = 1.0e-10;
    return half4(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x, c.a);
}

half4 hsv2rgb(half4 c) {
    half4 K = half4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
    half3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
    return half4(c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y), c.a);
}

static half3 videoYUVToRGB(half y, half2 uv) {
    uv -= half2(0.5, 0.5);
    return half3(y + 1.403 * uv.y, y - 0.344 * uv.x - 0.714 * uv.y, y + 1.770 * uv.x);
}

constant int VIDEO_DOWNSCALE_TAPS = 4;

kernel void videoBiPlanarDownscale(
    texture2d<half, access::sample> inTextureY [[ texture(0) ]],
    texture2d<half, access::sample> inTextureUV [[ texture(1) ]],
    texture2d<half, access::write> outTexture [[ texture(2) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    uint2 size = uint2(outTexture.get_width(), outTexture.get_height());
    if (any(gid >= size)) {
        return;
    }
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 cell = 1.0 / float2(size);
    half3 sum = half3(0.0);
    for (int j = 0; j < VIDEO_DOWNSCALE_TAPS; j++) {
        for (int i = 0; i < VIDEO_DOWNSCALE_TAPS; i++) {
            float2 position = (float2(gid) + (float2(i, j) + 0.5) / float(VIDEO_DOWNSCALE_TAPS)) * cell;
            sum += clamp(videoYUVToRGB(inTextureY.sample(sampler, position).r, inTextureUV.sample(sampler, position).rg), half3(0.0), half3(1.0));
        }
    }
    outTexture.write(half4(sum / half(VIDEO_DOWNSCALE_TAPS * VIDEO_DOWNSCALE_TAPS), 1.0), gid);
}

kernel void videoTriPlanarDownscale(
    texture2d<half, access::sample> inTextureY [[ texture(0) ]],
    texture2d<half, access::sample> inTextureU [[ texture(1) ]],
    texture2d<half, access::sample> inTextureV [[ texture(2) ]],
    texture2d<half, access::write> outTexture [[ texture(3) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    uint2 size = uint2(outTexture.get_width(), outTexture.get_height());
    if (any(gid >= size)) {
        return;
    }
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 cell = 1.0 / float2(size);
    half3 sum = half3(0.0);
    for (int j = 0; j < VIDEO_DOWNSCALE_TAPS; j++) {
        for (int i = 0; i < VIDEO_DOWNSCALE_TAPS; i++) {
            float2 position = (float2(gid) + (float2(i, j) + 0.5) / float(VIDEO_DOWNSCALE_TAPS)) * cell;
            half2 uv = half2(inTextureU.sample(sampler, position).r, inTextureV.sample(sampler, position).r);
            sum += clamp(videoYUVToRGB(inTextureY.sample(sampler, position).r, uv), half3(0.0), half3(1.0));
        }
    }
    outTexture.write(half4(sum / half(VIDEO_DOWNSCALE_TAPS * VIDEO_DOWNSCALE_TAPS), 1.0), gid);
}

kernel void videoBGRADownscale(
    texture2d<half, access::sample> inTexture [[ texture(0) ]],
    texture2d<half, access::write> outTexture [[ texture(1) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    uint2 size = uint2(outTexture.get_width(), outTexture.get_height());
    if (any(gid >= size)) {
        return;
    }
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 cell = 1.0 / float2(size);
    half3 sum = half3(0.0);
    for (int j = 0; j < VIDEO_DOWNSCALE_TAPS; j++) {
        for (int i = 0; i < VIDEO_DOWNSCALE_TAPS; i++) {
            float2 position = (float2(gid) + (float2(i, j) + 0.5) / float(VIDEO_DOWNSCALE_TAPS)) * cell;
            sum += inTexture.sample(sampler, position).rgb;
        }
    }
    outTexture.write(half4(sum / half(VIDEO_DOWNSCALE_TAPS * VIDEO_DOWNSCALE_TAPS), 1.0), gid);
}

vertex QuadVertexOut mainVideoVertex(
    const device Rectangle &rect [[ buffer(0) ]],
    const device uint2 &mirror [[ buffer(1) ]],
    const device float &angle [[ buffer(2) ]],
    const device float2 &edge [[ buffer(3) ]],
    unsigned int vid [[ vertex_id ]]
) {
    float2 quadVertex = quadVertices[vid];
   
    QuadVertexOut out;
    
    out.position = float4(rect.origin.x + quadVertex.x * rect.size.x, rect.origin.y + quadVertex.y * rect.size.y, 0.0, 1.0);
    out.position.x = -1.0 + out.position.x * 2.0;
    out.position.y = -1.0 + out.position.y * 2.0;
    
    float2 contentVertex = (quadVertex - edge) / (1.0 - 2.0 * edge);
    
    float sinX = sin(angle);
    float cosX = cos(angle);
    float2x2 rotationMatrix = float2x2( cosX, sinX, -sinX, cosX);
    contentVertex = (contentVertex - 0.5) * rotationMatrix + 0.5;
    
    out.uv = float2(contentVertex.x, 1.0 - contentVertex.y);
    out.uv.x = mix(out.uv.x, 1.0 - out.uv.x, mirror.x);
    out.uv.y = mix(out.uv.y, 1.0 - out.uv.y, mirror.y);
    
    return out;
}

fragment half4 mainVideoFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<half> texture [[ texture(0) ]],
    const device float &brightness [[ buffer(0) ]],
    const device float &saturation [[ buffer(1) ]],
    const device float4 &overlay [[ buffer(2) ]]
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    half4 color = texture.sample(sampler, in.uv);
    color = rgb2hsv(color);
    color.b = clamp(color.b * brightness, 0.0, 1.0);
    color.g = clamp(color.g * saturation, 0.0, 1.0);
    color = hsv2rgb(color);
    color.rgb += half3(overlay.rgb * overlay.a);
    color.rgb = min(color.rgb, half3(1.0, 1.0, 1.0));
    
    return half4(color.r, color.g, color.b, color.a);
}

fragment half4 videoBiPlanarFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<half> textureY [[ texture(0) ]],
    texture2d<half> textureUV [[ texture(1) ]]
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return half4(videoYUVToRGB(textureY.sample(sampler, in.uv).r, textureUV.sample(sampler, in.uv).rg), 1.0);
}

fragment half4 videoTriPlanarFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<half> textureY [[ texture(0) ]],
    texture2d<half> textureU [[ texture(1) ]],
    texture2d<half> textureV [[ texture(2) ]]
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    half2 uv = half2(textureU.sample(sampler, in.uv).r, textureV.sample(sampler, in.uv).r);
    return half4(videoYUVToRGB(textureY.sample(sampler, in.uv).r, uv), 1.0);
}

fragment half4 videoBGRAFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<half> texture [[ texture(0) ]]
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return half4(texture.sample(sampler, in.uv).rgb, 1.0);
}

constant int BLUR_SAMPLE_COUNT = 7;
constant float BLUR_OFFSETS[BLUR_SAMPLE_COUNT] = {
    -5.227545617192816,
    -3.3147990233346842,
    -1.4174297935376852,
    0.47225076494548685,
    2.364576440741639,
    4.268941421369995,
    6
};

constant float BLUR_WEIGHTS[BLUR_SAMPLE_COUNT] = {
    0.015167713616041436,
    0.10117053983645591,
    0.2894431725427234,
    0.3570581167968804,
    0.19014435646109845,
    0.0435647539906345,
    0.0034513467561660305
};

static void gaussianBlur(
    texture2d<half, access::sample> inTexture,
    texture2d<half, access::write> outTexture,
    float2 offset,
    uint2 gid
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    
    uint2 textureDim(outTexture.get_width(), outTexture.get_height());
    if(all(gid < textureDim)) {
        float3 outColor(0.0);
        
        float2 size(inTexture.get_width(), inTexture.get_height());
        
        float2 baseTexCoord = float2(gid);
        
        for (int i = 0; i < BLUR_SAMPLE_COUNT; i++) {
            outColor += float3(inTexture.sample(sampler, (baseTexCoord + offset * BLUR_OFFSETS[i]) / size).rgb) * BLUR_WEIGHTS[i];
        }

        outTexture.write(half4(half3(outColor * 0.65), 1.0), gid);
    }
}

kernel void gaussianBlurHorizontal(
    texture2d<half, access::sample> inTexture [[ texture(0) ]],
    texture2d<half,  access::write> outTexture [[ texture(1) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    gaussianBlur(inTexture, outTexture, float2(1, 0), gid);
}

kernel void gaussianBlurVertical(
    texture2d<half, access::sample> inTexture [[ texture(0) ]],
    texture2d<half, access::write> outTexture [[ texture(1) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    gaussianBlur(inTexture, outTexture, float2(0, 1), gid);
}
