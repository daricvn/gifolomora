# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(gifolomora LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "gifolomora")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")
if(DEFINED ENV{GM_UPSCALE_MODEL_RUNTIME})
  set(GM_UPSCALE_MODEL_RUNTIME "$ENV{GM_UPSCALE_MODEL_RUNTIME}" CACHE BOOL
    "Build model inference adapter" FORCE)
else()
  set(GM_UPSCALE_MODEL_RUNTIME ON CACHE BOOL "Build model inference adapter" FORCE)
endif()
if(DEFINED ENV{GM_UPSCALE_DIRECTML})
  set(GM_UPSCALE_DIRECTML "$ENV{GM_UPSCALE_DIRECTML}" CACHE BOOL
    "Use DirectML-enabled ONNX Runtime" FORCE)
else()
  set(GM_UPSCALE_DIRECTML ON CACHE BOOL "Use DirectML-enabled ONNX Runtime" FORCE)
endif()
if(GM_UPSCALE_MODEL_RUNTIME)
  add_subdirectory("../native/upscale" "${CMAKE_CURRENT_BINARY_DIR}/gm_upscale")
endif()


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

# Clear variant DLLs before installation. CMake can skip copying a different
# binary when its timestamp matches the installed file.
install(CODE "
  file(REMOVE \"${INSTALL_BUNDLE_LIB_DIR}/DirectML.dll\"
              \"${INSTALL_BUNDLE_LIB_DIR}/onnxruntime.dll\")
  " COMPONENT Runtime)

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
if(GM_UPSCALE_MODEL_RUNTIME)
  install(TARGETS gm_upscale RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
    COMPONENT Runtime)
  install(FILES "$<TARGET_FILE:onnxruntime>"
    DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
else()
  install(CODE "file(REMOVE \"${INSTALL_BUNDLE_LIB_DIR}/gm_upscale.dll\")" COMPONENT Runtime)
endif()

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# gm_shim.dll + its companion FFmpeg/codec DLLs (assets/bin/windows/, git-ignored -- built by
# scripts/build_ffmpeg_shim.ps1 or pulled from a release bundle). Must sit next to the exe for
# FfmpegDllBackend/GmShimRecorderEngine to load at runtime; there is no ffmpeg.exe fallback
# (PLAN.md §9 decision #2). install(DIRECTORY) re-copies on every build, same as flutter_assets
# above, so `flutter run`/`flutter build windows` alone is enough -- no manual script step needed.
set(FFMPEG_SHIM_DIR "${CMAKE_SOURCE_DIR}/../assets/bin/windows")
if(EXISTS "${FFMPEG_SHIM_DIR}")
  install(DIRECTORY "${FFMPEG_SHIM_DIR}/" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime FILES_MATCHING PATTERN "*.dll")
else()
  message(WARNING "assets/bin/windows/ not found -- gm_shim.dll won't be bundled. See scripts/build_ffmpeg_shim.ps1.")
endif()

# Install the qualified DirectML version after optional FFmpeg DLLs.
if(GM_UPSCALE_MODEL_RUNTIME AND GM_UPSCALE_DIRECTML)
  install(CODE "file(REMOVE \"${INSTALL_BUNDLE_LIB_DIR}/DirectML.dll\")" COMPONENT Runtime)
  install(FILES "${CMAKE_SOURCE_DIR}/../native/upscale/windows-directml/DirectML.dll"
    DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
endif()
