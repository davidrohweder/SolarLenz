#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

/// The same layout as `Look` in World.swift.
struct Look {
    float4 sun;      // where the light comes from
    float4 lens;     // direction of the Lens from the camera, and the cosine of its width
    float4 air;      // colour and strength
    float4 edge;     // colour of a star's edge, and 1 if the world makes its own light
    float4 surface;  // relief, softness of twilight, city lights, glint
    float4 show;     // cut the globe open, temperature, cut the clouds and air, 1 for a lumpy body
    float4 rings;    // inner and outer edge, in radii of the world
};

constexpr sampler mapSampler(coord::normalized, s_address::repeat, t_address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(4));
constexpr sampler ringSampler(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);

struct Spot {
    float3 at, normal, light, view, axis, centre;
    float radius, facing, sunward;
    float2 uv;
};

static Spot spot(realitykit::surface_parameters p, constant Look &look) {
    float4x4 m = p.uniforms().model_to_world();
    float3 local = p.geometry().model_position();
    Spot s;
    s.at = (m * float4(local, 1)).xyz;
    // On a globe the way out from the centre is exact, where the mesh's own normals are only close.
    s.normal = normalize(look.show.w > 0 ? p.geometry().normal() : (m * float4(local, 0)).xyz);
    s.light = normalize(look.sun.xyz - s.at);
    s.view = normalize(p.geometry().view_direction());
    s.axis = normalize(m[1].xyz);
    s.centre = m[3].xyz;
    s.radius = length(m[0].xyz);
    s.facing = saturate(dot(s.normal, s.view));
    s.sunward = dot(s.normal, s.light);
    s.uv = p.geometry().uv0();
    s.uv.y = 1 - s.uv.y;
    return s;
}

/// 1 inside the Lens, which is a cone from the camera.
static float inLens(Spot s, constant Look &look) { return dot(-s.view, look.lens.xyz) > look.lens.w ? 1 : 0; }

[[stitchable]] void worldSurface(realitykit::surface_parameters p, constant Look &look) {
    Spot s = spot(p, look);
    auto maps = p.textures();
    float3 base = float3(maps.base_color().sample(mapSampler, s.uv).rgb);

    // Hills and craters from the relief map. East is worked out from the pole.
    float3 east = normalize(cross(s.axis, s.normal) + float3(1e-5, 0, 0)), north = cross(s.normal, east);
    float2 slope = (float2(maps.normal().sample(mapSampler, s.uv).rg) * 2 - 1) * look.surface.x;
    float3 n = normalize(s.normal + east * slope.x + north * slope.y);
    float soft = look.surface.y;
    float day = saturate((dot(n, s.light) + soft) / (1 + soft)) * smoothstep(-0.12, 0.06, s.sunward);

    // The shadow that rings throw on their planet.
    float along = dot(s.centre - s.at, s.axis) / dot(s.light, s.axis);
    float hit = length(s.at + s.light * along - s.centre) / s.radius;
    if (along > 0 && hit > look.rings.x && hit < look.rings.y) { day *= 0.4; }

    float3 color = base * (day * 1.35 + 0.02);

    // Sunlight glinting off water. The map is roughness, so dark is shiny.
    float shine = 1 - float(maps.roughness().sample(mapSampler, s.uv).r);
    color += pow(saturate(dot(s.normal, normalize(s.light + s.view))), 90.0) * shine * saturate(s.sunward) * look.surface.w;
    // City lights.
    color += float3(maps.emissive_color().sample(mapSampler, s.uv).rgb) * (1 - smoothstep(-0.18, 0.08, s.sunward)) * look.surface.z;
    // Air seen edge-on.
    color += look.air.rgb * pow(1 - s.facing, 3.2) * smoothstep(-0.25, 0.5, s.sunward) * look.air.w;

    // Suns light themselves, and look dimmer and redder towards the edge.
    float3 own = base * (0.35 + pow(s.facing, 0.6) * 0.65) * 1.6 + look.edge.rgb * pow(1 - s.facing, 3.0) * 0.9;
    color = mix(color, own, look.edge.w);

    float inside = inLens(s, look);
    float3 heat = float3(maps.custom().sample(mapSampler, s.uv).rgb) * (0.55 + s.facing * 0.45);
    color = mix(color, heat, inside * look.show.y);

    // The cut: a slice through the centre that faces the camera, seen through the Lens.
    if (inside * look.show.x > 0) {
        float4x4 v = p.uniforms().world_to_view();
        float3 right = float3(v[0].x, v[1].x, v[2].x), up = float3(v[0].y, v[1].y, v[2].y), back = float3(v[0].z, v[1].z, v[2].z);
        float3 eye = -(right * v[3].x + up * v[3].y + back * v[3].z), out = normalize(eye - s.centre);
        float3 hit = eye - s.view * (dot(eye - s.centre, out) / dot(s.view, out)) - s.centre;
        float2 at = float2(dot(hit, right), -dot(hit, up)) / s.radius;
        at *= min(1.0, 0.985 / max(length(at), 1e-4));
        color = float3(maps.ambient_occlusion().sample(ringSampler, 0.5 + at * 0.5, level(0)).rgb);
    }
    p.surface().set_emissive_color(half3(color));
}

[[stitchable]] void cloudSurface(realitykit::surface_parameters p, constant Look &look) {
    Spot s = spot(p, look);
    float cover = float(p.textures().base_color().sample(mapSampler, s.uv).r);
    float shade = saturate((s.sunward + 0.1) / 1.1) * 1.3 + 0.015;
    p.surface().set_emissive_color(half3(half(shade)));
    p.surface().set_opacity(half(cover * 0.9 * (1 - inLens(s, look) * look.show.z)));
}

/// A thin shell just above the surface: bright on the day side, gone at its own outer edge.
[[stitchable]] void airSurface(realitykit::surface_parameters p, constant Look &look) {
    Spot s = spot(p, look);
    float glow = smoothstep(0.0, 0.26, s.facing) * (1 - smoothstep(0.26, 0.55, s.facing));
    float sunset = smoothstep(-0.25, 0.05, s.sunward) * (1 - smoothstep(0.05, 0.35, s.sunward));
    p.surface().set_emissive_color(half3(mix(look.air.rgb, float3(1, 0.45, 0.2), sunset * 0.35)));
    p.surface().set_opacity(half(glow * smoothstep(-0.25, 0.35, s.sunward) * look.air.w * (1 - inLens(s, look) * look.show.z)));
}

[[stitchable]] void ringSurface(realitykit::surface_parameters p, constant Look &look) {
    float4x4 m = p.uniforms().model_to_world();
    float3 at = (m * float4(p.geometry().model_position(), 1)).xyz, light = normalize(look.sun.xyz - at), to = m[3].xyz - at;
    // The planet's shadow falls across its rings.
    float along = dot(to, light), miss = length(to - light * along) / length(m[0].xyz);
    float lit = along > 0 ? smoothstep(0.97, 1.04, miss) : 1;
    half4 c = p.textures().base_color().sample(ringSampler, p.geometry().uv0());
    p.surface().set_emissive_color(half3(c.rgb * half(lit * 1.15 + 0.03)));
    p.surface().set_opacity(c.a);
}
