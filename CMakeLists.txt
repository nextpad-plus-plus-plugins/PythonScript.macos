cmake_minimum_required(VERSION 3.20)
project(PythonScript VERSION 1.0.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0")
# arm64 only: the bundled CPython runtime (python-build-standalone) is arm64.
set(CMAKE_OSX_ARCHITECTURES "arm64")
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

# Host plugin interface + Scintilla headers (read-only; NO host changes).
set(NPP_MACOS_DIR      "${CMAKE_SOURCE_DIR}/../../notepad-plus-plus-macos")
set(NPP_PLUGIN_INCLUDE "${NPP_MACOS_DIR}/src")
set(SCINTILLA_INCLUDE  "${NPP_MACOS_DIR}/scintilla/include")
set(LEXILLA_INCLUDE    "${NPP_MACOS_DIR}/lexilla/include")

# Bundled relocatable CPython (python-build-standalone, extracted into
# python-runtime/ by tools/fetch-python.sh — gitignored).
set(PY_RUNTIME "${CMAKE_SOURCE_DIR}/python-runtime/python")
set(PY_INCLUDE "${PY_RUNTIME}/include/python3.14")
set(PY_LIB     "${PY_RUNTIME}/lib/libpython3.14.dylib")
if(NOT EXISTS "${PY_INCLUDE}/Python.h")
    message(FATAL_ERROR "Bundled Python runtime missing: run tools/fetch-python.sh first")
endif()

# Vendored Boost 1.90 headers (from the upstream Windows repo's trimmed tree)
# + Boost.Python compiled from the boostorg/python sources at boost-1.90.0.
set(BOOST_ROOT_DIR "${CMAKE_SOURCE_DIR}/vendor/boost-full")

file(GLOB BOOST_PYTHON_SOURCES
    "${CMAKE_SOURCE_DIR}/vendor/boost-python/src/*.cpp"
    "${CMAKE_SOURCE_DIR}/vendor/boost-python/src/converter/*.cpp"
    "${CMAKE_SOURCE_DIR}/vendor/boost-python/src/object/*.cpp")

add_library(boost_python314 STATIC ${BOOST_PYTHON_SOURCES})
target_include_directories(boost_python314 PUBLIC "${BOOST_ROOT_DIR}" "${PY_INCLUDE}")
target_compile_definitions(boost_python314 PUBLIC
    BOOST_PYTHON_STATIC_LIB BOOST_ALL_NO_LIB)
target_compile_definitions(boost_python314 PRIVATE BOOST_PYTHON_SOURCE)
target_compile_options(boost_python314 PRIVATE -w)   # vendored: silence warnings
set_target_properties(boost_python314 PROPERTIES POSITION_INDEPENDENT_CODE ON)

# ── The plugin ───────────────────────────────────────────────────────────────

set(PS_PORTABLE_SOURCES
    src/WcharMbcsConverter.cpp
    src/ConfigFile.cpp
    src/PythonHandler.cpp
    src/PythonConsole.cpp
    src/NotepadPlusWrapper.cpp
    src/NotepadPython.cpp
    src/ScintillaWrapper.cpp
    src/ScintillaWrapperGenerated.cpp
    src/ScintillaPython.cpp
    src/EnumsWrapper.cpp
    src/Match.cpp
    src/MatchPython.cpp
    src/ReplacementContainer.cpp
    src/UTF8Iterator.cpp
    src/UtfConversion.cpp
    src/MacUnicode.cpp
    src/ScintillaCells.cpp
    src/CallbackExecArgs.cpp
    src/GILManager.cpp
    src/MainThread.cpp
    src/ScintillaCallbackCounter.cpp
    src/DepthCounter.cpp
    src/DynamicIDManager.cpp
    src/StaticIDAllocator.cpp
    src/NppAllocator.cpp
    src/ProcessExecute.cpp
    src/HelpController.cpp
    src/ArgumentException.cpp
    src/GroupNotFoundException.cpp
    src/InvalidValueProvidedException.cpp
    src/NotSupportedException.cpp
    src/NotAllowedInCallbackException.cpp)

set(PS_MAC_SOURCES
    mac/PluginMain.mm
    mac/MacShimSupport.mm
    mac/MenuManagerMac.mm
    mac/ConsoleDialogMac.mm
    mac/ConfigDialogMac.mm
    mac/PromptDialogMac.mm)

add_library(PythonScript SHARED ${PS_PORTABLE_SOURCES} ${PS_MAC_SOURCES})
target_include_directories(PythonScript PRIVATE
    src mac ${NPP_PLUGIN_INCLUDE} ${SCINTILLA_INCLUDE} ${LEXILLA_INCLUDE} ${PY_INCLUDE} ${BOOST_ROOT_DIR})
target_link_libraries(PythonScript PRIVATE boost_python314 "${PY_LIB}" "-framework Cocoa")
target_compile_options(PythonScript PRIVATE
    -Wall -Wno-unused-parameter -Wno-deprecated-declarations -fvisibility=hidden
    $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
set_target_properties(PythonScript PROPERTIES PREFIX "" SUFFIX ".dylib")
target_link_options(PythonScript PRIVATE
    "-Wl,-current_version,${PROJECT_VERSION}"
    "-Wl,-rpath,@loader_path/python/lib")
target_compile_definitions(PythonScript PRIVATE
    PYSCR_MAC_VERSION_STR="${PROJECT_VERSION}")
