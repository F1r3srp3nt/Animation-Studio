// Metal shading language source, compiled at runtime with `MTLDevice.makeLibrary(source:options:)`.
// Kept as a string so the renderer builds as a plain SwiftPM target with no resource bundle.
//
// Shading model “hcg.basic-lit.v1”: Blinn-Phong with a metallic/roughness approximation, up to four
// directional or point lights, ambient term, emissive term, and a cyan rim for the editor selection.
// No shadows, textures or image-based lighting in this milestone.

enum ShaderSource {
    static let metal = """
    #include <metal_stdlib>
    using namespace metal;

    struct Light {
        float4 positionOrDirection; // w = 0: direction the light travels; w = 1: position
        float4 colorIntensity;      // rgb linear colour, a intensity
        float4 params;              // x range (point lights)
    };

    struct FrameUniforms {
        float4x4 viewProjection;
        float4 cameraPosition;
        float4 ambient;             // rgb linear, already multiplied by intensity
        int4 lightCount;
        Light lights[4];
    };

    struct ObjectUniforms {
        float4x4 model;
        float4x4 normalMatrix;
        float4 baseColor;           // linear
        float4 emissive;            // linear, multiplied by intensity
        float4 material;            // x metallic, y roughness, z highlighted, w unlit
    };

    struct VertexIn {
        float3 position [[attribute(0)]];
        float3 normal [[attribute(1)]];
    };

    struct VertexOut {
        float4 position [[position]];
        float3 worldPosition;
        float3 normal;
    };

    vertex VertexOut lit_vertex(VertexIn in [[stage_in]],
                                constant FrameUniforms &frame [[buffer(1)]],
                                constant ObjectUniforms &object [[buffer(2)]]) {
        VertexOut out;
        float4 world = object.model * float4(in.position, 1.0);
        out.position = frame.viewProjection * world;
        out.worldPosition = world.xyz;
        out.normal = (object.normalMatrix * float4(in.normal, 0.0)).xyz;
        return out;
    }

    fragment float4 lit_fragment(VertexOut in [[stage_in]],
                                 bool frontFacing [[front_facing]],
                                 constant FrameUniforms &frame [[buffer(1)]],
                                 constant ObjectUniforms &object [[buffer(2)]]) {
        float3 base = object.baseColor.rgb;
        float3 n = normalize(in.normal);
        if (!frontFacing) { n = -n; }
        float3 v = normalize(frame.cameraPosition.xyz - in.worldPosition);

        if (object.material.w > 0.5) {
            // Editor gizmos: flat colour with a little view-dependent shading for depth.
            float facing = 0.65 + 0.35 * abs(dot(n, v));
            return float4(base * facing, 1.0);
        }

        float metallic = clamp(object.material.x, 0.0, 1.0);
        float roughness = clamp(object.material.y, 0.04, 1.0);
        float shininess = mix(256.0, 4.0, roughness);
        float3 specColor = mix(float3(0.04), base, metallic);
        float3 diffuseColor = base * (1.0 - metallic);

        float3 color = frame.ambient.rgb * base;
        int count = min(frame.lightCount.x, 4);
        for (int i = 0; i < count; i++) {
            Light light = frame.lights[i];
            float3 l;
            float attenuation = 1.0;
            if (light.positionOrDirection.w < 0.5) {
                l = normalize(-light.positionOrDirection.xyz);
            } else {
                float3 d = light.positionOrDirection.xyz - in.worldPosition;
                float dist = length(d);
                l = d / max(dist, 0.0001);
                float range = max(light.params.x, 0.001);
                attenuation = clamp(1.0 - dist / range, 0.0, 1.0);
                attenuation *= attenuation;
            }
            float ndl = max(dot(n, l), 0.0);
            float3 h = normalize(l + v);
            float spec = pow(max(dot(n, h), 0.0), shininess) * (shininess + 8.0) / 64.0;
            float3 radiance = light.colorIntensity.rgb * light.colorIntensity.a * attenuation;
            color += (diffuseColor + specColor * spec) * ndl * radiance;
        }
        color += object.emissive.rgb;
        if (object.material.z > 0.5) {
            float rim = pow(1.0 - max(dot(n, v), 0.0), 2.0);
            color += float3(0.10, 0.62, 0.78) * rim * 0.8;
        }
        return float4(color, 1.0);
    }

    struct LineIn {
        float3 position [[attribute(0)]];
        float4 color [[attribute(1)]];
    };

    struct LineOut {
        float4 position [[position]];
        float4 color;
    };

    vertex LineOut line_vertex(LineIn in [[stage_in]], constant FrameUniforms &frame [[buffer(1)]]) {
        LineOut out;
        out.position = frame.viewProjection * float4(in.position, 1.0);
        out.color = in.color;
        return out;
    }

    fragment float4 line_fragment(LineOut in [[stage_in]]) {
        return in.color;
    }
    """
}
