cmake_minimum_required(VERSION 3.18.1)
project(d4rt_vm LANGUAGES CXX)

add_library(d4rt_vm SHARED
  ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../third_party/tom_d4rt_ast/native/d4rt_vm.cpp
)

set_target_properties(d4rt_vm PROPERTIES
  CXX_STANDARD 20
  CXX_STANDARD_REQUIRED ON
)

target_compile_options(d4rt_vm PRIVATE -O3 -Wall -Wextra)
