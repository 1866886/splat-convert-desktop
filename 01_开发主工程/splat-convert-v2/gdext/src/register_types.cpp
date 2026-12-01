#include "register_types.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#include "splat_rd_engine.h"
#include "splat_compositor_effect.h"
#include "splat_session.h"
#include "splat_algorithms.h"
#include "splat_ai_runtime.h"

using namespace godot;

void initialize_splat_core_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    GDREGISTER_CLASS(SplatEditSession);
    GDREGISTER_CLASS(SplatRDEngine);
    GDREGISTER_CLASS(SplatCompositorEffect);
    GDREGISTER_CLASS(SplatAlgorithms);
    GDREGISTER_CLASS(SplatAIRuntime);
}

void uninitialize_splat_core_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
}

extern "C" {
GDExtensionBool GDE_EXPORT splat_core_library_init(
    GDExtensionInterfaceGetProcAddress p_get_proc_address,
    const GDExtensionClassLibraryPtr p_library,
    GDExtensionInitialization *r_initialization) {
    GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
    init_obj.register_initializer(initialize_splat_core_module);
    init_obj.register_terminator(uninitialize_splat_core_module);
    init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_obj.init();
}
}
