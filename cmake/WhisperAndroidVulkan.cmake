# Use the NDK's Android loader and Khronos's C++ and SPIR-V headers.
set(_fw_vulkan_sdk "$ENV{FLUTTER_WHISPER_ANDROID_VULKAN_SDK}")
if(NOT EXISTS "${_fw_vulkan_sdk}/include/vulkan/vulkan.hpp" OR
   NOT EXISTS "${_fw_vulkan_sdk}/include/spirv/unified1/spirv.hpp")
  message(FATAL_ERROR
    "Set FLUTTER_WHISPER_ANDROID_VULKAN_SDK to the prefix from tool/setup_android_vulkan.sh.")
endif()
set(Vulkan_INCLUDE_DIR "${_fw_vulkan_sdk}/include" CACHE PATH "Khronos headers" FORCE)
find_package(SPIRV-Headers CONFIG REQUIRED
  PATHS "${_fw_vulkan_sdk}" NO_DEFAULT_PATH NO_CMAKE_FIND_ROOT_PATH)
find_program(Vulkan_GLSLC_EXECUTABLE glslc NO_CMAKE_FIND_ROOT_PATH)
if(NOT Vulkan_GLSLC_EXECUTABLE)
  message(FATAL_ERROR "Android Vulkan builds require glslc on the host PATH.")
endif()

function(fw_guard_android_vulkan_loader)
  set(_source_dir "${FLUTTER_WHISPER_CPP_DIR}/ggml/src/ggml-vulkan")
  set(_source "${_source_dir}/ggml-vulkan.cpp")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_source}")
  file(READ "${_source}" _code)
  set(_call "    uint32_t api_version = vk::enumerateInstanceVersion();")
  set(_features "    vkGetPhysicalDeviceFeatures2(vkdev, &device_features2);")
  string(FIND "${_code}" "${_call}" _position)
  string(FIND "${_code}" "${_features}" _features_position)
  get_target_property(_sources ggml-vulkan SOURCES)
  if(_position EQUAL -1 OR _features_position EQUAL -1 OR
     NOT "ggml-vulkan.cpp" IN_LIST _sources)
    message(FATAL_ERROR "Review the Android Vulkan loader guard for this whisper.cpp version.")
  endif()
  # Android API 24 can expose only Vulkan 1.0, without this entry point.
  string(REPLACE "${_call}" [=[
    uint32_t api_version = vkGetInstanceProcAddr(VK_NULL_HANDLE, "vkEnumerateInstanceVersion")
        ? vk::enumerateInstanceVersion() : VK_API_VERSION_1_0;]=] _code "${_code}")
  # Keep newer Vulkan functions out of the ELF imports at minSdk 24.
  string(REPLACE "${_features}" [=[
    if (vkdev.getProperties().apiVersion < VK_API_VERSION_1_2) {
        return false;
    }
    vkGetPhysicalDeviceFeatures2(vkdev, &device_features2);]=]
    _code "${_code}")
  string(REPLACE "vkGetPhysicalDeviceFeatures2("
    "VULKAN_HPP_DEFAULT_DISPATCHER.vkGetPhysicalDeviceFeatures2(" _code "${_code}")
  set(_adapter "${CMAKE_CURRENT_BINARY_DIR}/whisper_android_vulkan.cpp")
  file(CONFIGURE OUTPUT "${_adapter}" CONTENT "${_code}" @ONLY)
  list(REMOVE_ITEM _sources "ggml-vulkan.cpp")
  set_property(TARGET ggml-vulkan PROPERTY SOURCES "${_sources};${_adapter}")
  target_include_directories(ggml-vulkan PRIVATE "${_source_dir}")
endfunction()
