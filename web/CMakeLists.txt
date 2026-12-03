cmake_minimum_required(VERSION 3.20)
project(flutter_whisper_web LANGUAGES C CXX)

set(CMAKE_POLICY_VERSION_MINIMUM 3.5)

if(NOT EMSCRIPTEN)
  message(FATAL_ERROR "Configure this target with emcmake.")
endif()

# Emscripten can report x86 as its host-compatible processor name.
set(CMAKE_SYSTEM_PROCESSOR wasm32)

include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperSource.cmake")

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_IS_DEV OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(GGML_CUDA OFF CACHE BOOL "" FORCE)
set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
option(FLUTTER_WHISPER_WEBGPU "Build the WebGPU WebAssembly variant" OFF)
set(GGML_WEBGPU "${FLUTTER_WHISPER_WEBGPU}" CACHE BOOL "" FORCE)
set(GGML_WEBGPU_JSPI ON CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
add_subdirectory("${FLUTTER_WHISPER_CPP_DIR}" whisper_cpp EXCLUDE_FROM_ALL)
include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperNativeVad.cmake")

add_executable(flutter_whisper flutter_whisper_web_bridge.cpp)
target_include_directories(flutter_whisper PRIVATE "${FLUTTER_WHISPER_CPP_DIR}/include")
target_link_libraries(flutter_whisper PRIVATE whisper)
target_compile_options(flutter_whisper PRIVATE "-pthread" "-msimd128")
set(_fw_web_module createFlutterWhisperModule)
if(FLUTTER_WHISPER_WEBGPU)
  set(_fw_web_module createFlutterWhisperWebGpuModule)
  target_link_options(flutter_whisper PRIVATE
    "-sJSPI_EXPORTS=['fw_web_create','fw_web_destroy','fw_web_transcribe_v2']")
endif()
target_link_options(flutter_whisper PRIVATE
  "$<$<CONFIG:Release>:-O1>"
  "-sMODULARIZE=1"
  "-sEXPORT_NAME=${_fw_web_module}"
  "-sENVIRONMENT=worker"
  "-sINCOMING_MODULE_JS_API=['locateFile','mainScriptUrlOrBlob','print','printErr']"
  "-sALLOW_MEMORY_GROWTH=1"
  "-sMAXIMUM_MEMORY=4294967296"
  "-sFILESYSTEM=1"
  "-sPTHREAD_POOL_SIZE=4"
  "-sEXPORTED_FUNCTIONS=['_malloc','_free','_fw_web_create','_fw_web_destroy','_fw_web_uses_gpu','_fw_web_transcribe_v2']"
  "-sEXPORTED_RUNTIME_METHODS=['FS','cwrap','ccall','HEAPF32']"
  "-msimd128"
  "-pthread"
)
set_target_properties(flutter_whisper PROPERTIES OUTPUT_NAME "flutter_whisper" SUFFIX ".js")
if(FLUTTER_WHISPER_WEBGPU)
  set_target_properties(flutter_whisper PROPERTIES OUTPUT_NAME "flutter_whisper_webgpu")
endif()
