// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stand-ins for Emscripten, so test/native/run.sh can build native/screen_native.cpp on Linux: calls to the page
// land in net_test.cpp.
#pragma once
#include <cstddef>
#define EMSCRIPTEN_KEEPALIVE __attribute__((used))
void test_hook();
void test_hook(const unsigned char* p, size_t n);
void test_hook(int what, int value);
#define EM_ASM(code, ...) test_hook(__VA_ARGS__)
