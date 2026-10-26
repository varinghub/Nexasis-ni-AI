package com.varinghub.nexasisni;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Locale;

/** Exercises the exact JNI source compiled into the APK, using a real GGUF. */
public final class LocalLlamaBridge {
    private native void nativeLoadModel(String path, int threads);
    private native byte[] nativeGenerate(String[] roles, String[] contents, int limit, float temperature, Object progress);
    private native void nativeCancel();
    private native void nativeResetCancel();
    private native void nativeUnload();

    public static final class Progress {
        boolean prompt;
        boolean streamedText;
        String latest = "";
        public void onProgress(byte[] text, int tokens, String phase) {
            if (phase.equals("prompt")) prompt = true;
            latest = new String(text, StandardCharsets.UTF_8);
            if (phase.equals("generating") && !latest.isEmpty()) streamedText = true;
        }
    }

    private String reply(String[] roles, String[] messages) {
        nativeResetCancel();
        Progress progress = new Progress();
        String result = new String(nativeGenerate(roles, messages, 32, 0.0f, progress), StandardCharsets.UTF_8);
        if (!progress.prompt || !progress.streamedText || !progress.latest.equals(result))
            throw new AssertionError("Missing or inconsistent live generation callbacks");
        return result.trim();
    }

    private void expectError(String fragment, Runnable action) {
        try {
            action.run();
            throw new AssertionError("Expected error containing: " + fragment);
        } catch (IllegalStateException error) {
            if (!error.getMessage().toLowerCase(Locale.ROOT).contains(fragment)) throw error;
        }
    }

    public static void main(String[] args) throws Exception {
        System.load(Path.of(args[0]).toAbsolutePath().toString());
        LocalLlamaBridge bridge = new LocalLlamaBridge();
        bridge.expectError("not loaded", () -> bridge.nativeGenerate(new String[]{"user"}, new String[]{"Hello"}, 16, 0, null));
        bridge.nativeLoadModel(Path.of(args[1]).toAbsolutePath().toString(), 4);
        if (args.length > 2 && args[2].equals("quality")) {
            String system = Files.readString(Path.of(args[3]));
            String question = "how fix apache security header vulnerability in apache on ubuntu 20";
            for (int run = 0; run < 3; run++) {
                bridge.nativeResetCancel();
                Progress progress = new Progress();
                String[] roles = run == 1 ? new String[]{"system", "user", "assistant", "user"} : new String[]{"system", "user"};
                String[] content = run == 1 ? new String[]{system, "My server uses Ubuntu 20 and Apache.", "Understood.", question} : new String[]{system, question};
                String output = new String(bridge.nativeGenerate(roles, content, 256, 0.3f, progress), StandardCharsets.UTF_8);
                System.out.println("QUALITY RUN " + run + "\n" + output);
                if (!output.equals(progress.latest)) throw new AssertionError("Final callback differs from final response");
                if (output.contains("#Region") || output.contains("ExplanationExplanation") || output.contains("window/tab/window/tab"))
                    throw new AssertionError("Reported degeneration reproduced");
            }
            bridge.nativeUnload();
            return;
        }
        String answer = bridge.reply(new String[]{"system", "user"}, new String[]{"You are a helpful assistant.", "What is 2 + 2? Reply with the number only."});
        if (!answer.contains("4")) throw new AssertionError("Unexpected arithmetic response: " + answer);
        System.out.println("PASS model inference: " + answer);
        String history = bridge.reply(new String[]{"system", "user", "assistant", "user"},
            new String[]{"You are a helpful assistant.", "My name is Varinder.", "Hello, Varinder.", "What is my name? Reply with the name only."});
        if (!history.toLowerCase(Locale.ROOT).contains("varinder")) throw new AssertionError("History missing: " + history);
        System.out.println("PASS conversation history: " + history);
        bridge.nativeCancel();
        bridge.expectError("cancelled", () -> bridge.nativeGenerate(new String[]{"user"}, new String[]{"Hello"}, 32, 0, null));
        bridge.nativeResetCancel();
        bridge.expectError("context too long", () -> bridge.nativeGenerate(new String[]{"user"}, new String[]{"hello ".repeat(5000)}, 32, 0, null));
        bridge.nativeUnload();
        bridge.expectError("not loaded", () -> bridge.nativeGenerate(new String[]{"user"}, new String[]{"Hello"}, 16, 0, null));
        Path invalid = Files.createTempFile("invalid-model", ".gguf");
        try {
            Files.writeString(invalid, "This is not a GGUF model.");
            bridge.expectError("invalid", () -> bridge.nativeLoadModel(invalid.toString(), 1));
        } finally { Files.deleteIfExists(invalid); }
        System.out.println("PASS cancellation, long context, unload and invalid GGUF errors");
    }
}
