cmake_minimum_required(VERSION 3.20)
project(NKMapCore VERSION 1.0.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(ZLIB QUIET)

add_library(nkmapcore STATIC
    Sources/NKMapCore/GeoProjection.cpp
    Sources/NKMapCore/MappedFile.cpp
    Sources/NKMapCore/FourKzVfs.cpp
    Sources/NKMapCore/RoadNetwork.cpp
    Sources/NKMapCore/Router.cpp
    Sources/NKMapCore/OfflineSearch.cpp
    Sources/NKMapCore/SpeedCamera.cpp
    Sources/NKMapCore/Assets.cpp
    Sources/NKMapCore/VectorTileEncoder.cpp
    Sources/NKMapCore/NKMapCore.cpp
)

target_include_directories(nkmapcore PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/Sources/NKMapCore/include
)

if(ZLIB_FOUND)
    target_link_libraries(nkmapcore PUBLIC ZLIB::ZLIB)
else()
    get_filename_component(CXX_BIN_DIR "${CMAKE_CXX_COMPILER}" DIRECTORY)
    find_file(MINGW_ZLIB_DLL NAMES zlib1.dll libz.dll PATHS "${CXX_BIN_DIR}" NO_DEFAULT_PATH)
    if(MINGW_ZLIB_DLL)
        message(STATUS "Linking directly against toolchain zlib DLL: ${MINGW_ZLIB_DLL}")
        target_link_libraries(nkmapcore PUBLIC "${MINGW_ZLIB_DLL}")
    else()
        target_link_libraries(nkmapcore PUBLIC z)
    endif()
endif()

if(MSVC)
    target_compile_options(nkmapcore PRIVATE /W4 /utf-8)
else()
    target_compile_options(nkmapcore PRIVATE -Wall -Wextra -Wpedantic)
endif()

add_executable(test_nkmapcore
    Tests/test_nkmapcore.cpp
)
target_link_libraries(test_nkmapcore PRIVATE nkmapcore)
