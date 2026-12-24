cmake_minimum_required(VERSION 3.5.0)
project(sonicmux_audio)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(sonicmux_audio SHARED
    audio_gateway.cpp
    napi_init.cpp
    smx1_protocol.cpp
)

target_include_directories(sonicmux_audio PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
target_compile_options(sonicmux_audio PRIVATE -Wall -Wextra -Wpedantic)
target_link_libraries(sonicmux_audio PUBLIC
    libace_napi.z.so
    libnative_avscreen_capture.so
    libohaudio.so
)
