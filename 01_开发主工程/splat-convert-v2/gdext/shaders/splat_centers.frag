#version 460
// SAFE_PROFILE / Centers fragment shader — hardware Reverse-Z depth test against Godot opaque scene depth
// (enables pixel-exact occlusion of 8-corner white AABB brackets in Centers mode!) + translucent measure viz alpha.

layout(set = 0, binding = 5) uniform sampler2D u_scene_depth;

layout(location = 0) in vec4 v_color;
layout(location = 1) in float v_ndc_z;
layout(location = 0) out vec4 out_color;

void main() {
    if (v_color.a < 0.02) discard;
    ivec2 px = ivec2(gl_FragCoord.xy);
    float scene_z = texelFetch(u_scene_depth, px, 0).r;
    if (v_ndc_z < scene_z) discard;
    float a = clamp(v_color.a, 0.02, 1.0);
    // Output premultiplied color matching composite_to_scene.comp expectation
    out_color = vec4(v_color.rgb * a, a);
}
