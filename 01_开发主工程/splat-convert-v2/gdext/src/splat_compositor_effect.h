#pragma once

#include <godot_cpp/classes/compositor_effect.hpp>
#include <godot_cpp/classes/render_data.hpp>

namespace godot {

// Platform-adapted Godot 4.6 CompositorEffect:
// - Uses EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT on Mobile AND Desktop (verified in Godot 4.6-stable Mobile renderer!)
// - Sets access_resolved_depth = true for Reverse-Z pixel-exact occlusion against Godot opaque meshes/characters/gizmos
class SplatCompositorEffect : public CompositorEffect {
    GDCLASS(SplatCompositorEffect, CompositorEffect);

protected:
    static void _bind_methods();

public:
    SplatCompositorEffect();
    ~SplatCompositorEffect() override;

    void _render_callback(int32_t p_effect_callback_type, RenderData *p_render_data) override;

    String get_platform_hook_name() const;
};

} // namespace godot
