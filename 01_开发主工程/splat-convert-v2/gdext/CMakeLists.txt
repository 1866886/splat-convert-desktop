cmake_minimum_required(VERSION 3.25)
project(splat_core VERSION 2.0.0 LANGUAGES CXX C)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(THIRD_PARTY_DIR "${CMAKE_CURRENT_LIST_DIR}/../third_party")
set(PROJECT_DIR "${CMAKE_CURRENT_LIST_DIR}/../project")
set(GODOTCPP_TARGET "template_debug" CACHE STRING "")
option(USE_PREBUILT_GODOTCPP "Link prebuilt godot-cpp static library for 1.5s incremental builds" OFF)
set(PREBUILT_GODOTCPP_DIR "" CACHE PATH "")

if(USE_PREBUILT_GODOTCPP AND EXISTS "${PREBUILT_GODOTCPP_DIR}/bin/libgodot-cpp.windows.${GODOTCPP_TARGET}.x86_64.lib")
    add_library(godot_cpp_prebuilt STATIC IMPORTED)
    set_target_properties(godot_cpp_prebuilt PROPERTIES
        IMPORTED_LOCATION "${PREBUILT_GODOTCPP_DIR}/bin/libgodot-cpp.windows.${GODOTCPP_TARGET}.x86_64.lib"
        INTERFACE_INCLUDE_DIRECTORIES "${THIRD_PARTY_DIR}/godot-cpp/include;${PREBUILT_GODOTCPP_DIR}/godot-cpp/gen/include;${THIRD_PARTY_DIR}/godot-cpp/gdextension"
    )
    if(GODOTCPP_TARGET STREQUAL "template_debug")
        set_property(TARGET godot_cpp_prebuilt APPEND PROPERTY INTERFACE_COMPILE_DEFINITIONS DEBUG_ENABLED)
    endif()
    set_property(TARGET godot_cpp_prebuilt APPEND PROPERTY INTERFACE_COMPILE_DEFINITIONS GDEXTENSION HOT_RELOAD_ENABLED WINDOWS_ENABLED THREADS_ENABLED TYPED_METHOD_BIND _HAS_EXCEPTIONS=0)
    set(GODOTCPP_LINK_TARGET godot_cpp_prebuilt)
    set(GODOTCPP_SUFFIX ".windows.${GODOTCPP_TARGET}.x86_64")
    set(GODOTCPP_PLATFORM "windows")
    if(MSVC)
        set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")
    endif()
else()
    set(GODOTCPP_CUSTOM_API_FILE "${THIRD_PARTY_DIR}/extension_api.json" CACHE FILEPATH "" FORCE)
    set(GODOTCPP_PRECISION "single" CACHE STRING "" FORCE)
    set(GODOTCPP_USE_HOT_RELOAD ON CACHE BOOL "" FORCE)
    set(GODOTCPP_ENABLE_TESTING OFF CACHE BOOL "" FORCE)
    add_subdirectory("${THIRD_PARTY_DIR}/godot-cpp" "${CMAKE_CURRENT_BINARY_DIR}/godot-cpp" SYSTEM)
    get_target_property(GODOTCPP_SUFFIX godot::cpp GODOTCPP_SUFFIX)
    get_target_property(GODOTCPP_PLATFORM godot::cpp GODOTCPP_PLATFORM)
    set(GODOTCPP_LINK_TARGET godot::cpp)
endif()

if(ANDROID)
    add_link_options(-Wl,-z,max-page-size=16384)
endif()

set(ORT_DIR "${THIRD_PARTY_DIR}/onnxruntime-dml")
set(ORT_INCLUDE_DIR "${ORT_DIR}/build/native/include")
set(ORT_LIB_DIR "${ORT_DIR}/runtimes/win-x64/native")

add_library(splat_core SHARED
    src/register_types.h
    src/register_types.cpp
    src/splat_types.h
    src/splat_io.h
    src/splat_io.cpp
    src/splat_session.h
    src/splat_session.cpp
    src/splat_rd_engine.h
    src/splat_rd_engine.cpp
    src/splat_radix_sorter.h
    src/splat_radix_sorter.cpp
    src/splat_compositor_effect.h
    src/splat_compositor_effect.cpp
    src/splat_algorithms.h
    src/splat_algorithms.cpp
    src/splat_ai_runtime.h
    src/splat_ai_runtime.cpp
)

target_include_directories(splat_core PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/src"
)

target_link_libraries(splat_core PRIVATE ${GODOTCPP_LINK_TARGET})

if(WIN32 AND EXISTS "${ORT_INCLUDE_DIR}/onnxruntime_c_api.h")
    target_compile_definitions(splat_core PRIVATE SPLAT_HAS_ORT_DML=1 NOMINMAX WIN32_LEAN_AND_MEAN)
    target_include_directories(splat_core PRIVATE "${ORT_INCLUDE_DIR}")
endif()

if(MSVC)
    target_compile_options(splat_core PRIVATE /W3 $<$<NOT:$<CONFIG:Debug>>:/O2> /utf-8 /bigobj /MT /Zc:__cplusplus)
else()
    target_compile_options(splat_core PRIVATE -O3 -fvisibility=hidden)
endif()

set_target_properties(splat_core PROPERTIES
    PREFIX "lib"
    OUTPUT_NAME "splat_core${GODOTCPP_SUFFIX}"
    RUNTIME_OUTPUT_DIRECTORY "$<1:${PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}>"
    LIBRARY_OUTPUT_DIRECTORY "$<1:${PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}>"
)

if(WIN32 AND EXISTS "${ORT_LIB_DIR}/onnxruntime.dll")
    add_custom_command(TARGET splat_core POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${ORT_LIB_DIR}/onnxruntime.dll" "${PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}/onnxruntime.dll"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${ORT_LIB_DIR}/onnxruntime_providers_shared.dll" "${PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}/onnxruntime_providers_shared.dll"
    )
endif()
