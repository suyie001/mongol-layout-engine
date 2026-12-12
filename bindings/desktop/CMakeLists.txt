cmake_minimum_required(VERSION 3.18)
project(mongol_layout_engine_desktop C)

set(MGL_FFI_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../rust/mgl_ffi/include")
set(MGL_FFI_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../rust/target/release")

add_executable(mgl_c_smoke examples/c_smoke.c)
target_include_directories(mgl_c_smoke PRIVATE "${MGL_FFI_INCLUDE_DIR}")
target_link_directories(mgl_c_smoke PRIVATE "${MGL_FFI_LIB_DIR}")
target_link_libraries(mgl_c_smoke PRIVATE mgl_ffi)
