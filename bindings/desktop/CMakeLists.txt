cmake_minimum_required(VERSION 3.18)
project(mongol_layout_engine_desktop LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(MGL_FFI_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../rust/mgl_ffi/include")
set(MGL_FFI_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../rust/target/release")

add_executable(mgl_c_smoke examples/c_smoke.c)
target_include_directories(mgl_c_smoke PRIVATE "${MGL_FFI_INCLUDE_DIR}")
target_link_directories(mgl_c_smoke PRIVATE "${MGL_FFI_LIB_DIR}")
target_link_libraries(mgl_c_smoke PRIVATE mgl_ffi)

add_executable(mgl_cpp_demo examples/cpp_demo.cpp)
target_include_directories(mgl_cpp_demo PRIVATE "${MGL_FFI_INCLUDE_DIR}")
target_link_directories(mgl_cpp_demo PRIVATE "${MGL_FFI_LIB_DIR}")
target_link_libraries(mgl_cpp_demo PRIVATE mgl_ffi)
