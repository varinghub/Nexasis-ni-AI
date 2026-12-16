package com.varinghub.nexasisni;

import java.nio.charset.StandardCharsets;

// Standalone host smoke test of the same JNI entry points as the Kotlin object.
public class LocalLlamaBridge {
    native void nativeLoadModel(String path, int threads, int context);
    native int nativeLoadProjector(String path, int threads);
    native byte[] nativeGenerateMedia(String[] roles, String[] contents, int limit,
                                     float temperature, Object callback, String[] paths, String[] kinds);
    native void nativeCancel();
    native void nativeResetCancel();
    native void nativeUnload();
    native byte[] nativeGenerate(String[] roles, String[] contents, int limit,
                                float temperature, Object callback);

    byte[] ask() {
        return nativeGenerate(new String[]{"user"}, new String[]{"What is the capital of France?"},
                              24, 0.0f, null);
    }

    void expectFailure(String reason) {
        try {
            ask();
            throw new AssertionError(reason);
        } catch (IllegalStateException expected) {
            if (!expected.getMessage().contains(reason)) throw expected;
        }
    }

    public static void main(String[] args) {
        System.loadLibrary("nexasisni_jni");
        var bridge = new LocalLlamaBridge();
        bridge.nativeLoadModel(args[0], 2, 1024);
        try {
            bridge.nativeCancel();
            bridge.expectFailure("cancelled");
            bridge.nativeResetCancel();
            String reply = new String(bridge.ask(), StandardCharsets.UTF_8).trim();
            if (reply.isEmpty()) throw new AssertionError("Empty response");
            System.out.println(reply);
        } finally {
            bridge.nativeUnload();
        }
        bridge.expectFailure("not loaded");
        if (args.length == 4) {
            bridge.nativeLoadModel(args[1], 2, 2048);
            try {
                if ((bridge.nativeLoadProjector(args[2], 2) & 1) == 0)
                    throw new AssertionError("Missing vision support");
                byte[] result = bridge.nativeGenerateMedia(new String[]{"user"},
                    new String[]{"Describe this screenshot."}, 32, 0.1f, null,
                    new String[]{args[3]}, new String[]{"image"});
                String description = new String(result, StandardCharsets.UTF_8).trim();
                if (description.isEmpty()) throw new AssertionError("No image response");
                System.out.println(description);
            } finally {
                bridge.nativeUnload();
            }
        }
    }
}
