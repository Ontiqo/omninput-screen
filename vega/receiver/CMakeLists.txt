# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

# The Turbo Module: odp's receiver (the static library vega/build.sh makes from vega/native for each architecture
# into native/<arch>/) with Vega's audio interface.
cmake_minimum_required(VERSION 3.22)

project(OdpReceiver VERSION 1.0 LANGUAGES CXX C)

set(CMAKE_MODULE_PATH ${CMAKE_BINARY_DIR} ${CMAKE_MODULE_PATH})
set(CMAKE_PREFIX_PATH ${CMAKE_BINARY_DIR} ${CMAKE_PREFIX_PATH})
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
  add_link_options("LINKER:--no-undefined" "LINKER:-z,defs")
endif()

set(HEADERS
  kepler/turbo-modules/generated/OdpReceiverSpec.h
  kepler/turbo-modules/OdpReceiver.h
  kepler/turbo-modules/Sound.h
  kepler/turbo-modules/odp_vega.h
)
set(SOURCES
  kepler/turbo-modules/generated/OdpReceiverSpec.cpp
  kepler/turbo-modules/OdpReceiver.cpp
  kepler/turbo-modules/Sound.cpp
  kepler/AutoLinkInit.cpp
)

find_package(Apmf REQUIRED)
find_package(Kepler REQUIRED)
find_package(turbomoduleAPI CONFIG REQUIRED)

kepler_add_idl_import_library(odp_audio_idl PACKAGES com.amazon.kepler.audio)

kepler_add_turbo_module_library(OdpReceiver SHARED ${HEADERS} ${SOURCES})

# The Rust receiver for this architecture (x86_64 for the Vega Virtual Device, armv7 for Fire TV, aarch64 for an
# Apple silicon Mac's virtual device).
set(ODP_NATIVE ${CMAKE_CURRENT_SOURCE_DIR}/native/${CMAKE_SYSTEM_PROCESSOR}/libomninput_screen_vega.a)
if(NOT EXISTS ${ODP_NATIVE})
  message(FATAL_ERROR "${ODP_NATIVE} is missing: run vega/build.sh (it builds vega/native for each architecture)")
endif()
target_link_libraries(OdpReceiver PRIVATE odp_audio_idl ${ODP_NATIVE} pthread dl m)

install(TARGETS OdpReceiver)
