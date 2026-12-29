cmake_minimum_required(VERSION 3.14)
project(upscale_reference LANGUAGES CXX)
set(ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../..")
set(NATIVE "${ROOT}/native/upscale")
add_subdirectory("${NATIVE}" adapter)
add_executable(check_tiles check_tiles.cpp)
target_compile_features(check_tiles PRIVATE cxx_std_17)
target_include_directories(check_tiles PRIVATE "${NATIVE}/include")
target_link_libraries(check_tiles PRIVATE gm_upscale "${NATIVE}/windows/onnxruntime.lib")
add_custom_command(TARGET check_tiles POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "$<TARGET_FILE:gm_upscale>" "${NATIVE}/windows/onnxruntime.dll"
    "$<TARGET_FILE_DIR:check_tiles>")
enable_testing()
foreach(model IN ITEMS 4xLocalSRPhoto_PULSE-96x12 4xLocalSRIllustration_PULSE-64x8)
  add_test(NAME "${model}" COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx")
endforeach()
