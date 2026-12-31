cmake_minimum_required(VERSION 3.14)
project(gm_upscale LANGUAGES CXX)
option(GM_UPSCALE_MODEL_RUNTIME "Build model inference adapter" ON)
if(NOT GM_UPSCALE_MODEL_RUNTIME)
  return()
endif()

add_library(gm_upscale SHARED model_runner.cpp)
if(WIN32)
  target_sources(gm_upscale PRIVATE video_model_runner.cpp)
endif()
target_compile_features(gm_upscale PRIVATE cxx_std_17)
target_include_directories(gm_upscale PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include")

if(WIN32)
  set(ORT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/windows")
  if(DEFINED ENV{GM_VIDEO_DIRECTML_PACKAGES})
    file(TO_CMAKE_PATH "$ENV{GM_VIDEO_DIRECTML_PACKAGES}" GM_VIDEO_DIRECTML_PACKAGES)
    set(GM_VIDEO_DIRECTML_PACKAGES "${GM_VIDEO_DIRECTML_PACKAGES}" CACHE PATH
      "Verified Windows DirectML packages" FORCE)
  endif()
  if(GM_VIDEO_DIRECTML_PACKAGES)
    set(VIDEO_DML_PACKAGES "${GM_VIDEO_DIRECTML_PACKAGES}")
    set(ORT_ROOT "${VIDEO_DML_PACKAGES}/ort/runtimes/win-x64/native")
    target_include_directories(gm_upscale BEFORE PRIVATE
      "${VIDEO_DML_PACKAGES}/ort/build/native/include"
      "${VIDEO_DML_PACKAGES}/dml/include")
    target_compile_definitions(gm_upscale PRIVATE GM_VIDEO_DIRECTML NOMINMAX)
    target_link_libraries(gm_upscale PRIVATE d3d12 dxgi
      "${VIDEO_DML_PACKAGES}/dml/bin/x64-win/DirectML.lib")
  endif()
  add_library(onnxruntime SHARED IMPORTED)
  set_target_properties(onnxruntime PROPERTIES
    IMPORTED_IMPLIB "${ORT_ROOT}/onnxruntime.lib"
    IMPORTED_LOCATION "${ORT_ROOT}/onnxruntime.dll")
elseif(ANDROID)
  set(ORT_LIB "${CMAKE_CURRENT_SOURCE_DIR}/android/${ANDROID_ABI}/libonnxruntime.so")
  if(NOT EXISTS "${ORT_LIB}")
    message(FATAL_ERROR "ONNX Runtime 1.22.0 is not packaged for ${ANDROID_ABI}")
  endif()
  add_library(onnxruntime SHARED IMPORTED)
  set_target_properties(onnxruntime PROPERTIES IMPORTED_LOCATION "${ORT_LIB}")
endif()

target_link_libraries(gm_upscale PRIVATE onnxruntime)
