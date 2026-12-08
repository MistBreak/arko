cmake_minimum_required(VERSION 3.22.1)
project(arkohermes CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_link_options("-Wl,-z,max-page-size=16384")

find_package(hermes-engine REQUIRED CONFIG)
find_package(fbjni REQUIRED CONFIG)
find_package(ReactAndroid REQUIRED CONFIG)

add_library(arkohermes SHARED ${ARKO_SCRIPT_SHIM} src/main/cpp/arko_js_profiler.cpp)
if(NOT ARKO_SCRIPT_LOGS)
  target_compile_definitions(arkohermes PRIVATE ARKO_SCRIPT_QUIET)
endif()
target_compile_options(arkohermes PRIVATE -fexceptions -frtti -Wall -Werror)
target_link_libraries(arkohermes hermes-engine::hermesvm ReactAndroid::jsi fbjni::fbjni log)

add_library(arkotalk SHARED src/main/cpp/arko_talk.cpp)
target_compile_options(arkotalk PRIVATE -Wall -Wextra -Werror -fno-exceptions)
target_link_libraries(arkotalk dl)
