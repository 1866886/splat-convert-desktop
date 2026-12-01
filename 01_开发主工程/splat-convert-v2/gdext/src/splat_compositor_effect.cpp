#include "splat_compositor_effect.h"
#include "splat_rd_engine.h"

#include <godot_cpp/classes/render_scene_buffers_rd.hpp>
#include <godot_cpp/classes/render_scene_data_rd.hpp>
#include <godot_cpp/classes/os.hpp>

using namespace godot;

void SplatCompositorEffect::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_platform_hook_name"), &SplatCompositorEffect::get_platform_hook_name);
}

SplatCompositorEffect::SplatCompositorEffect() {
    // Platform adapter: Godot 4.6 Mobile renderer invokes PRE_TRANSPARENT (never POST_SKY).
    // Aligning both Desktop Forward+ and Android Mobile on PRE_TRANSPARENT ensures identical
    // Reverse-Z depth occlusion against opaque characters/meshes while keeping transparent glass
    // rendered in the subsequent transparent pass cleanly.
    set_effect_callback_type(EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT);
    set_access_resolved_depth(true);
    set_enabled(true);
}

SplatCompositorEffect::~SplatCompositorEffect() = default;

String SplatCompositorEffect::get_platform_hook_name() const {
    return "EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT";
}

void SplatCompositorEffect::_render_callback(int32_t p_effect_callback_type, RenderData *p_render_data) {
    if (!p_render_data) return;
    SplatRDEngine *engine = SplatRDEngine::get_active_instance();
    if (!engine) return;

    Ref<RenderSceneBuffers> buffers = p_render_data->get_render_scene_buffers();
    RenderSceneBuffersRD *buffers_rd = Object::cast_to<RenderSceneBuffersRD>(buffers.ptr());
    RenderSceneDataRD *scene_data = Object::cast_to<RenderSceneDataRD>(p_render_data->get_render_scene_data());
    if (!buffers_rd || !scene_data) return;

    const uint32_t view_count = buffers_rd->get_view_count();
    for (uint32_t v = 0; v < view_count; ++v) {
        engine->render_in_compositor(buffers_rd, scene_data, static_cast<int32_t>(v));
    }
}
