# whisper.cpp 1.9.5 registers a Metal device even when no usable device,
# command queue, or kernel library was initialized.
set(_fw_metal_source_dir "${FLUTTER_WHISPER_CPP_DIR}/ggml/src/ggml-metal")
set(_fw_metal_source "${_fw_metal_source_dir}/ggml-metal.cpp")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_fw_metal_source}")
file(READ "${_fw_metal_source}" _fw_metal_code)
set(_fw_metal_registration [=[                auto * dev = ggml_backend_metal_device_init(&reg, i);
                devs.emplace_back(dev);

                reg_ctx->devices.push_back(dev);]=])
string(FIND "${_fw_metal_code}" "${_fw_metal_registration}" _fw_metal_position)
get_target_property(_fw_metal_sources ggml-metal SOURCES)
if(_fw_metal_position EQUAL -1 OR NOT "ggml-metal.cpp" IN_LIST _fw_metal_sources)
  message(FATAL_ERROR "Review the Metal device registration adapter for this whisper.cpp version.")
endif()

string(REPLACE "${_fw_metal_registration}" [=[                // Use the Metal deployment range of the upstream XCFramework.
                if (__builtin_available(macOS 13.3, iOS 16.4, *)) {
                    auto * dev = ggml_backend_metal_device_init(&reg, i);
                    const auto ctx = static_cast<ggml_metal_device_t>(dev->context);
                    if (!ggml_metal_device_get_obj(ctx) ||
                        !ggml_metal_device_get_queue(ctx) ||
                        !ggml_metal_device_get_library(ctx)) {
                        ggml_backend_metal_device_free(dev);
                        continue;
                    }
                    devs.emplace_back(dev);
                    reg_ctx->devices.push_back(dev);
                } else {
                    break;
                }]=] _fw_metal_code "${_fw_metal_code}")
set(_fw_metal_adapter "${CMAKE_CURRENT_BINARY_DIR}/whisper_metal.cpp")
file(CONFIGURE OUTPUT "${_fw_metal_adapter}" CONTENT "${_fw_metal_code}" @ONLY)
list(REMOVE_ITEM _fw_metal_sources "ggml-metal.cpp")
set_property(TARGET ggml-metal PROPERTY SOURCES "${_fw_metal_sources};${_fw_metal_adapter}")
target_include_directories(ggml-metal PRIVATE "${_fw_metal_source_dir}")
