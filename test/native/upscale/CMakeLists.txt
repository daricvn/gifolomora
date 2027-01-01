cmake_minimum_required(VERSION 3.14)
project(upscale_reference LANGUAGES CXX)
option(GM_UPSCALE_REQUIRE_GPU "Fail qualification tests if DirectML dispatch is unavailable" OFF)
set(ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../..")
set(NATIVE "${ROOT}/native/upscale")
add_subdirectory("${NATIVE}" adapter)
if(GM_UPSCALE_REQUIRE_GPU AND NOT GM_UPSCALE_DIRECTML)
  message(FATAL_ERROR "GPU qualification requires GM_UPSCALE_DIRECTML=ON")
endif()
target_compile_definitions(gm_upscale PRIVATE GM_UPSCALE_TESTING=1)
add_executable(check_tiles check_tiles.cpp)
target_compile_features(check_tiles PRIVATE cxx_std_17)
target_include_directories(check_tiles PRIVATE "${NATIVE}/include")
target_link_libraries(check_tiles PRIVATE gm_upscale onnxruntime dxgi)
add_custom_command(TARGET check_tiles POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "$<TARGET_FILE:gm_upscale>" "$<TARGET_FILE:onnxruntime>"
    "$<TARGET_FILE_DIR:check_tiles>")
if(GM_UPSCALE_DIRECTML)
  add_custom_command(TARGET check_tiles POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${NATIVE}/windows-directml/DirectML.dll" "$<TARGET_FILE_DIR:check_tiles>")
endif()
enable_testing()
foreach(model IN ITEMS 4xLocalSRPhoto_PULSE-96x12 4xLocalSRIllustration_PULSE-64x8)
  foreach(size IN ITEMS "192;192" "193;193" "224;224" "256;256" "257;257" "321;197" "256;193" "193;256" "511;511" "512;512" "513;513" "512;321" "321;512")
    list(GET size 0 width)
    list(GET size 1 height)
    add_test(NAME "${model}-${width}x${height}"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" ${width} ${height})
  endforeach()
  add_test(NAME "${model}-512x512-transparent"
    COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --transparent)
  add_test(NAME "${model}-512x512-cancelled"
    COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --cancel)
  add_test(NAME "${model}-512x512-cpu"
    COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --cpu)
  if(GM_UPSCALE_DIRECTML)
    add_test(NAME "${model}-512x512-fallback"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --fallback)
    add_test(NAME "${model}-512x512-placement"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --placement)
    add_test(NAME "${model}-2048x1152-placement"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 2048 1152 --placement)
    add_test(NAME "${model}-513x321-placement"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 513 321 --placement)
    add_test(NAME "${model}-321x513-fallback"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 321 513 --fallback)
    add_test(NAME "${model}-512x512-cancel-gpu"
      COMMAND check_tiles "${ROOT}/assets/models/${model}.onnx" 512 512 --cancel-gpu)
    if(NOT GM_UPSCALE_REQUIRE_GPU)
      set_tests_properties(
        "${model}-512x512-fallback" "${model}-512x512-placement" "${model}-512x512-cancel-gpu"
        "${model}-2048x1152-placement" "${model}-513x321-placement" "${model}-321x513-fallback"
        PROPERTIES SKIP_RETURN_CODE 77)
    endif()
  endif()
endforeach()
