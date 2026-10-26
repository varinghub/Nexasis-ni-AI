# Background generation and Retry acceptance checks

Install v0.1.4 over Nexasis-ni-AI Test; do not uninstall or clear app data.
Allow notifications and load a model. No Internet permission is requested.

1. Start a plain text request. Open another app; the generation notification
   should remain, update token counts and offer Cancel.
2. Lock the screen while generation is active. Return after 30 seconds; the
   same request should have continued, with no duplicate or reset conversation.
3. Open the app using the notification. The existing engine should reconnect,
   including when the previous Activity was destroyed or removed from Recents.
4. Cancel through the notification. Generation must stop, CPU/screen locks
   release and late native callbacks must not overwrite a newer request.
5. Complete an image/file query, then press Retry in the conversation toolbar.
   The original question and extracted text should be used; no repeated OCR
   is needed and the previous answer must not be part of the retry prompt.
6. Reopen saved history and Retry again. Extracted attachment text should still
   be available. If OCR had never finished and the source cache is gone,
   reattach the original file before retrying.
7. On completion/error, the foreground notification must disappear and normal
   screen timeout return. No service or CPU wake lock should remain idle.

Force-stop or actual process death is outside uninterrupted execution. Open the
app again to recover the last journal checkpoint as incomplete. No automatic
resend is performed. Larger models may still exhaust an 8GB phone, and inference
speed/answer accuracy are separate unresolved concerns.
