// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stand-ins for Emscripten, so test/native/run.sh can build native/screen_native.cpp on Linux: calls to the page
// land in net_test.cpp.
#pragma once
#define EM_FUNC_SIG_VI 1
#define EM_FUNC_SIG_VII 2
void test_run(int sig, void* f, int a, int b = 0);
#define emscripten_async_run_in_main_runtime_thread(sig, f, ...) test_run(sig, (void*)(f), __VA_ARGS__)
