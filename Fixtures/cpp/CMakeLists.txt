cmake_minimum_required(VERSION 3.20)
project(WoodyCPPFixture LANGUAGES CXX)
add_executable(woody-cpp-fixture main.cpp)
set_property(TARGET woody-cpp-fixture PROPERTY CXX_STANDARD 17)
