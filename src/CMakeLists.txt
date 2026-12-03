# Shared native runtime build for Android, Linux, iOS and macOS.
cmake_minimum_required(VERSION 3.14)

project(flutter_whisper_plugin LANGUAGES C CXX)
cmake_policy(VERSION 3.14...3.25)
set(CMAKE_POLICY_VERSION_MINIMUM 3.5)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

get_filename_component(FLUTTER_WHISPER_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/.." ABSOLUTE)
include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperSource.cmake")

# Link whisper.cpp and GGML statically into the FFI runtime.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_IS_DEV OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
set(GGML_CUDA OFF CACHE BOOL "" FORCE)

set(_fw_default_backend CPU)
if(APPLE)
  set(_fw_default_backend METAL)
endif()
set(FLUTTER_WHISPER_GPU_BACKEND "${_fw_default_backend}" CACHE STRING
    "Native backend: CPU, METAL (Apple) or VULKAN (Android and Linux)")
if(DEFINED ENV{FLUTTER_WHISPER_GPU_BACKEND})
  string(TOUPPER "$ENV{FLUTTER_WHISPER_GPU_BACKEND}" _FW_GPU_BACKEND_ENV)
  set(FLUTTER_WHISPER_GPU_BACKEND "${_FW_GPU_BACKEND_ENV}" CACHE STRING
      "Native backend: CPU, METAL (Apple) or VULKAN (Android and Linux)" FORCE)
endif()
set_property(CACHE FLUTTER_WHISPER_GPU_BACKEND PROPERTY STRINGS CPU METAL VULKAN)

set(_fw_metal OFF)
set(_fw_vulkan OFF)
if(APPLE AND FLUTTER_WHISPER_GPU_BACKEND STREQUAL "METAL")
  set(_fw_metal ON)
  enable_language(OBJC ASM)
  # Embed the kernels in the static archive carried by the XCFramework.
  set(GGML_METAL_EMBED_LIBRARY ON CACHE BOOL "" FORCE)
elseif((ANDROID OR CMAKE_SYSTEM_NAME STREQUAL "Linux")
       AND FLUTTER_WHISPER_GPU_BACKEND STREQUAL "VULKAN")
  set(_fw_vulkan ON)
  if(ANDROID)
    include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperAndroidVulkan.cmake")
  endif()
elseif(NOT FLUTTER_WHISPER_GPU_BACKEND STREQUAL "CPU")
  message(FATAL_ERROR
    "Backend ${FLUTTER_WHISPER_GPU_BACKEND} is not supported on ${CMAKE_SYSTEM_NAME}.")
endif()
set(GGML_METAL "${_fw_metal}" CACHE BOOL "" FORCE)
set(GGML_VULKAN "${_fw_vulkan}" CACHE BOOL "" FORCE)

message(STATUS "flutter_whisper source: ${FLUTTER_WHISPER_CPP_DIR}")
message(STATUS "flutter_whisper target: ${CMAKE_SYSTEM_NAME}/${CMAKE_SYSTEM_PROCESSOR}")
message(STATUS "flutter_whisper GPU backend: ${FLUTTER_WHISPER_GPU_BACKEND}")

add_subdirectory(
  "${FLUTTER_WHISPER_CPP_DIR}"
  "${CMAKE_CURRENT_BINARY_DIR}/whisper_cpp"
  EXCLUDE_FROM_ALL)
include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperNativeVad.cmake")
if(_fw_metal)
  include("${CMAKE_CURRENT_SOURCE_DIR}/../cmake/WhisperMetal.cmake")
endif()
if(ANDROID AND _fw_vulkan)
  fw_guard_android_vulkan_loader()
endif()

if(APPLE)
  set(_fw_library_type STATIC)
else()
  set(_fw_library_type SHARED)
endif()
add_library(flutter_whisper_plugin ${_fw_library_type}
  mp3_decoder.cpp
  "${FLUTTER_WHISPER_ROOT}/windows/flutter_whisper_bridge.cpp")

target_include_directories(flutter_whisper_plugin PRIVATE
  "${FLUTTER_WHISPER_ROOT}/windows"
  "${FLUTTER_WHISPER_CPP_DIR}/include"
  "${FLUTTER_WHISPER_CPP_DIR}/ggml/include")
target_link_libraries(flutter_whisper_plugin PRIVATE whisper)
target_compile_definitions(flutter_whisper_plugin PUBLIC DART_SHARED_LIB)

set_target_properties(flutter_whisper_plugin PROPERTIES
  OUTPUT_NAME "flutter_whisper_plugin"
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES)

if(ANDROID)
  # Android 15+ devices may use 16 KiB memory pages.
  target_link_options(flutter_whisper_plugin PRIVATE
    "-Wl,-z,max-page-size=16384"
    "-Wl,--exclude-libs,ALL")
elseif(UNIX AND NOT APPLE)
  target_link_options(flutter_whisper_plugin PRIVATE "-Wl,--exclude-libs,ALL")
endif()
