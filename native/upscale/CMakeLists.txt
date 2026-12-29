cmake_minimum_required(VERSION 3.14)
project(gm_upscale LANGUAGES CXX)
option(GM_UPSCALE_MODEL_RUNTIME "Build model inference adapter" ON)
if(NOT GM_UPSCALE_MODEL_RUNTIME)
  return()
endif()

add_library(gm_upscale SHARED model_runner.cpp)
target_compile_features(gm_upscale PRIVATE cxx_std_17)
target_include_directories(gm_upscale PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include")

if(WIN32)
  set(ORT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/windows")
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
