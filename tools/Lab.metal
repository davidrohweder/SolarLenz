#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
[[visible]] void labSurface(realitykit::surface_parameters p) {
    constexpr sampler s(filter::linear, address::repeat);
    float2 uv = p.geometry().uv0();
    uv.y = 1 - uv.y;
    p.surface().set_emissive_color(half3(p.textures().base_color().sample(s, uv).rgb));
}
