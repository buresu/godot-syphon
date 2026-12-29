cmake_minimum_required(VERSION 3.15)

project(godot-syphon VERSION 1.0.1)

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE "Debug" CACHE STRING "Build type" FORCE)
endif()

set(CMAKE_INCLUDE_CURRENT_DIR ON)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(CMAKE_GENERATOR_PLATFORM MATCHES "arm64|aarch64|ARM64" OR CMAKE_SYSTEM_PROCESSOR MATCHES "arm64|aarch64|ARM64")
    set(ARCH "arm64")
elseif(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(ARCH "x86_64")
else()
    set(ARCH "x86_32")
endif()

# godot-cpp
set(GODOTCPP_DEFAULT_API_VERSION "4.4")
add_subdirectory("${PROJECT_SOURCE_DIR}/lib/godot-cpp")

# Syphon
include(ExternalProject)
ExternalProject_Add(
    Syphon
    SOURCE_DIR ${PROJECT_SOURCE_DIR}/lib/Syphon-Framework
    CONFIGURE_COMMAND ""
    BUILD_COMMAND
        xcodebuild
        -project Syphon.xcodeproj
        -scheme Syphon
        -configuration Release
        CONFIGURATION_BUILD_DIR=${CMAKE_BINARY_DIR}
        build
    BUILD_IN_SOURCE TRUE
    INSTALL_COMMAND ""
)

enable_language(OBJCXX)

file(GLOB_RECURSE INCLUDES
    "src/*.hh"
    "src/*.hpp"
)
file(GLOB_RECURSE SOURCES
    "src/*.mm"
    "src/*.cpp"
)

add_library(GodotSyphon SHARED ${SOURCES} ${INCLUDES})

set_target_properties(GodotSyphon PROPERTIES
    PREFIX "lib"
    OUTPUT_NAME "godot-syphon.$<IF:$<PLATFORM_ID:Darwin>,macos,linux>.$<IF:$<CONFIG:Debug>,debug,release>.${ARCH}"
)

add_dependencies(GodotSyphon Syphon)

target_compile_definitions(GodotSyphon PRIVATE GL_SILENCE_DEPRECATION)

target_compile_options(GodotSyphon PRIVATE
    "-F${CMAKE_BINARY_DIR}"
    -fvisibility=hidden
    -fvisibility-inlines-hidden
    -fobjc-arc
)

target_link_options(GodotSyphon PRIVATE "-F${CMAKE_BINARY_DIR}")

target_link_libraries(GodotSyphon PRIVATE
    godot::cpp
    "-framework Cocoa"
    "-framework Metal"
    "-framework IOSurface"
    "-framework OpenGL"
    "-framework Syphon"
)

target_include_directories(GodotSyphon PRIVATE
    ${CMAKE_CURRENT_BINARY_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/lib/godot-cpp/gdextension
    ${PROJECT_SOURCE_DIR}/lib/godot-cpp/include
    ${PROJECT_SOURCE_DIR}/lib/godot-cpp/gen/include
)

set_target_properties(GodotSyphon PROPERTIES
    SKIP_RPATH TRUE
    BUILD_RPATH_USE_ORIGIN TRUE
    SKIP_BUILD_RPATH FALSE
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_RPATH_USE_LINK_PATH FALSE
    INSTALL_RPATH "@loader_path"
)

install(TARGETS GodotSyphon
    RUNTIME DESTINATION "${PROJECT_SOURCE_DIR}/demo/addons/godot-syphon/bin"
    LIBRARY DESTINATION "${PROJECT_SOURCE_DIR}/demo/addons/godot-syphon/bin"
)
install(
    DIRECTORY "${CMAKE_BINARY_DIR}/Syphon.framework"
    DESTINATION "${PROJECT_SOURCE_DIR}/demo/addons/godot-syphon/bin"
)
