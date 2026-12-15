#!/usr/bin/env bash
# Linux JNI smoke test. Requires JDK 17+, CMake, Ninja and a chat GGUF.
set -euo pipefail
cd "$(dirname "$0")/../.."
ll=third_party/llama-v0.7.0
out="${BUILD_DIR:-$(mktemp -d)}"
cmake -S "$ll" -B "$out" -G Ninja -DCMAKE_BUILD_TYPE=Debug \
  -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DLLAMA_BUILD_COMMON=ON \
  -DLLAMA_BUILD_MTMD=ON -DMTMD_VIDEO=OFF -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_OPENSSL=OFF
cmake --build "$out" --target llama-common mtmd -j 2
"$JAVA_HOME/bin/javac" -d "$out" agent/verification/LocalLlamaBridge.java
g++ -std=c++17 -shared -fPIC -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux" \
  -I"$ll/include" -I"$ll/ggml/include" -I"$ll/common" -I"$ll/tools/mtmd" -I"$ll/vendor" \
  android/app/src/main/cpp/local_llama_bridge.cpp -L"$out/bin" -lllama-common -lmtmd -lllama -lggml \
  -o "$out/bin/libnexasisni_jni.so"
LD_LIBRARY_PATH="$out/bin" "$JAVA_HOME/bin/java" -cp "$out" com.varinghub.nexasisni.LocalLlamaBridge "$@"
