cmake_minimum_required(VERSION 3.18)
if(NOT CMAKE_HOST_APPLE)
  message(FATAL_ERROR "The macOS port must be configured on a Mac with the macOS SDK.")
endif()
set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "Apple Silicon architecture")
if(NOT CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
  message(FATAL_ERROR "This experimental port supports arm64 only.")
endif()
project(AliceHubMacOS LANGUAGES C CXX)
if(NOT APPLE OR NOT CMAKE_SYSTEM_NAME STREQUAL "Darwin")
  message(FATAL_ERROR "Select the macOS SDK, not an iOS SDK.")
endif()
include(FetchContent)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type")
endif()

# Reuse the desktop targets, their library/import/save/MOD code, and the
# independent engine processes. The Linux name is a legacy shared desktop flag.
set(ALICEHUB_LINUX ON CACHE BOOL "Enable existing desktop targets" FORCE)
set(ALICEHUB_MACOS ON CACHE BOOL "Enable Darwin-specific desktop code" FORCE)
set(XSYSTEM35_SDL_VERSION 2 CACHE STRING "SDL major version" FORCE)
set(ENABLE_DEBUGGER OFF CACHE BOOL "Disable optional System 3.5 debugger" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Prefer static fetched dependencies" FORCE)
set(CGLM_SHARED OFF CACHE BOOL "" FORCE)
set(CGLM_STATIC ON CACHE BOOL "" FORCE)
add_compile_definitions(ALICEHUB_MACOS)
find_package(Python3 REQUIRED COMPONENTS Interpreter)
find_package(SDL2 CONFIG REQUIRED)
find_package(SDL2_mixer CONFIG REQUIRED)
add_library(sdl_mixer INTERFACE)
target_link_libraries(sdl_mixer INTERFACE SDL2_mixer::SDL2_mixer)
find_package(Freetype REQUIRED)
find_package(PNG REQUIRED)
find_package(JPEG REQUIRED)
find_package(ZLIB REQUIRED)
find_package(LibArchive REQUIRED)
find_package(CURL REQUIRED)
find_package(Iconv REQUIRED)

get_filename_component(REPO_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
execute_process(COMMAND git describe --tags --always
  WORKING_DIRECTORY "${REPO_ROOT}" OUTPUT_VARIABLE ALICEHUB_APP_VERSION
  OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
if(NOT ALICEHUB_APP_VERSION)
  set(ALICEHUB_APP_VERSION "dev")
endif()

set(MAC_APP "${CMAKE_BINARY_DIR}/AliceHub.app")
set(MAC_BIN "${MAC_APP}/Contents/MacOS")
set(MAC_RES "${MAC_APP}/Contents/Resources/alicehub")
# The existing hub configures its fonts, artwork, support files and other
# data into this path, rather than into the source tree.
set(ALICEHUB_LINUX_ASSETS_DIR "${MAC_RES}")
add_subdirectory("${REPO_ROOT}/cmake/switch/hub" hub)
add_subdirectory("${REPO_ROOT}/xsystem4" xsystem4)
add_subdirectory("${REPO_ROOT}/xsystem35" xsystem35)
add_subdirectory("${REPO_ROOT}/cmake/system3" system3)

foreach(engine xsystem4 xsystem35 system3)
  target_link_libraries(${engine} PRIVATE Iconv::Iconv)
endforeach()

FetchContent_GetProperties(system3_source SOURCE_DIR SYSTEM3_SOURCE_DIR)
if(NOT SYSTEM3_SOURCE_DIR)
  get_directory_property(SYSTEM3_SOURCE_DIR DIRECTORY "${REPO_ROOT}/cmake/system3"
    DEFINITION system3_source_SOURCE_DIR)
endif()
if(NOT EXISTS "${SYSTEM3_SOURCE_DIR}/resources/mda")
  message(FATAL_ERROR "System 3 runtime assets not found.")
endif()

# Native iPad-inspired SwiftUI frontend; retain the existing SDL target.
find_program(ALICEHUB_XCRUN xcrun REQUIRED)
execute_process(COMMAND "${ALICEHUB_XCRUN}" --sdk macosx --show-sdk-path
  RESULT_VARIABLE SWIFT_SDK_RESULT OUTPUT_VARIABLE SWIFT_SDK
  OUTPUT_STRIP_TRAILING_WHITESPACE)
if(NOT SWIFT_SDK_RESULT EQUAL 0 OR NOT SWIFT_SDK)
  message(FATAL_ERROR "Could not locate macOS SDK for SwiftUI")
endif()
set(SWIFT_MIN_OS "${CMAKE_OSX_DEPLOYMENT_TARGET}")
if(NOT SWIFT_MIN_OS)
  set(SWIFT_MIN_OS 12.0)
endif()
set(MAC_NATIVE_SOURCES
  "${CMAKE_CURRENT_LIST_DIR}/swiftui/MacBridge.swift"
  "${CMAKE_CURRENT_LIST_DIR}/swiftui/DownloadTasks.swift"
  "${CMAKE_CURRENT_LIST_DIR}/swiftui/ManagementViews.swift"
  "${CMAKE_CURRENT_LIST_DIR}/swiftui/AliceHubMacApp.swift")
set(MAC_NATIVE_BIN "${CMAKE_BINARY_DIR}/AliceHubNative")
add_custom_command(OUTPUT "${MAC_NATIVE_BIN}"
  COMMAND "${ALICEHUB_XCRUN}" --sdk macosx swiftc
    -swift-version 5 -parse-as-library -O
    -target "arm64-apple-macos${SWIFT_MIN_OS}" -sdk "${SWIFT_SDK}"
    ${MAC_NATIVE_SOURCES} -o "${MAC_NATIVE_BIN}"
  DEPENDS ${MAC_NATIVE_SOURCES}
  COMMENT "Compiling native macOS SwiftUI launcher" VERBATIM)
add_custom_target(macos_native_ui DEPENDS "${MAC_NATIVE_BIN}")

configure_file(Info.plist.in "${CMAKE_BINARY_DIR}/AliceHub-Info.plist" @ONLY)
add_custom_target(macos_app ALL
  COMMAND ${CMAKE_COMMAND} -E make_directory "${MAC_BIN}" "${MAC_RES}/system3/fonts"
    "${MAC_RES}/system3/mda" "${MAC_RES}/xsystem4/shaders" "${MAC_RES}/support"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CMAKE_BINARY_DIR}/AliceHub-Info.plist" "${MAC_APP}/Contents/Info.plist"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "${REPO_ROOT}/docs/online-download-terms.md" "${MAC_APP}/Contents/Resources/online-download-terms.md"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "${MAC_NATIVE_BIN}" "${MAC_BIN}/AliceHub"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:AliceHub>" "${MAC_BIN}/AliceHubClassic"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:xsystem4>" "${MAC_BIN}/xsystem4"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:xsystem35>" "${MAC_BIN}/xsystem35"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:system3>" "${MAC_BIN}/system3"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${REPO_ROOT}/xsystem4/shaders" "${MAC_RES}/xsystem4/shaders"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${SYSTEM3_SOURCE_DIR}/resources/mda" "${MAC_RES}/system3/mda"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "${REPO_ROOT}/xsystem35/fonts/MTLc3m.ttf" "${MAC_RES}/system3/fonts/MTLc3m.ttf"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_BINARY_DIR}/system3/licenses" "${MAC_RES}/support/system3"
  DEPENDS macos_native_ui AliceHub xsystem4 xsystem35 system3
  COMMENT "Staging the local macOS developer application"
  VERBATIM)
