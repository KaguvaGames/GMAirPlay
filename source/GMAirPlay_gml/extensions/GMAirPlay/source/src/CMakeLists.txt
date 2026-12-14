set(SRC_DIR ${CMAKE_CURRENT_LIST_DIR})

# =============================================================================
# GameMaker iOS integration (optional)
# =============================================================================
set(EXT_GM_XCODEPROJ_OVERRIDE "/ABS/PATH/TO/GAME.xcodeproj" CACHE STRING "" FORCE)
set(EXT_GM_APP_TARGET_OVERRIDE "" CACHE STRING "" FORCE)

# =============================================================================
# Public headers for Apple XCFramework packaging
# =============================================================================
set(EXT_PUBLIC_HEADERS_IOS
    "${CMAKE_SOURCE_DIR}/src/ios/${PROJECT_NAME}_ios.h;${CMAKE_SOURCE_DIR}/code_gen/ios/${PROJECT_NAME}Internal_ios.h"
    CACHE STRING "Semicolon-separated list of public headers to embed in the iOS xcframework")

# =============================================================================
# Sources
#   src/apple    everything, for iOS and macOS
#   src/ios      the class extgen expects on iOS
#   (HTML5: GMAirPlay.js. Windows, Linux and Android have no native code: the simulated TV is GML)
# =============================================================================
if(NOT APPLE)
  message(FATAL_ERROR "GMAirPlay has native code for iOS and macOS only: on other platforms the simulated TV is GML")
endif()
file(GLOB TARGET_SRCS CONFIGURE_DEPENDS "${SRC_DIR}/apple/*.mm")
if(CMAKE_OSX_SYSROOT MATCHES "iphone")
  list(APPEND TARGET_SRCS "${SRC_DIR}/ios/GMAirPlay_ios.mm")
  target_compile_definitions(${PROJECT_NAME} PRIVATE GLES_SILENCE_DEPRECATION) # it is what GameMaker renders with
else()
  target_compile_definitions(${PROJECT_NAME} PRIVATE GL_SILENCE_DEPRECATION)
  target_link_libraries(${PROJECT_NAME} PRIVATE "-framework Cocoa" "-framework OpenGL" "-framework IOSurface" "-framework AVKit"
                        "-framework AVFoundation" "-framework CoreMedia" "-framework CoreVideo" "-framework QuartzCore")
endif()

target_sources(${PROJECT_NAME} PRIVATE ${TARGET_SRCS})
target_include_directories(${PROJECT_NAME} PRIVATE "${SRC_DIR}")
