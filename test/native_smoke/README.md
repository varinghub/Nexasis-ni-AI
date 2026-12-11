# Real-model JNI smoke test

This Linux host harness compiles the same C++ bridge used by the APK. It checks model generation and history, live progress callbacks, cancellation, context overflow, unload and malformed GGUF errors. It does not measure Android phone performance.

The bridge links the vendored multimodal library in 0.1.11. This harness exercises text inference. The [Android phone checklist](../../docs/BUILD-STATUS.md#phone-checks-still-pending) covers projector loading, media decoding, and media inference with a real model pair.

Set JAVA_HOME to a real JDK 17. With CMake, Ninja and a C++17 compiler installed:

```sh
cmake -S test/native_smoke -B /tmp/nexasis-native-test -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build /tmp/nexasis-native-test --target nexasisni_jni -j 2
javac -d /tmp/nexasis-native-test/classes test/native_smoke/LocalLlamaBridge.java
java -Xmx256m -cp /tmp/nexasis-native-test/classes com.varinghub.nexasisni.LocalLlamaBridge /tmp/nexasis-native-test/libnexasisni_jni.so /absolute/path/model.gguf
```

Validated models: Google `gemma-4-E4B_q4_0-it.gguf` and Qwen `qwen2.5-1.5b-instruct-q4_k_m.gguf`. Model files are not included.
