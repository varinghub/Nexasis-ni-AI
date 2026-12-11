package com.varinghub.nexasisni

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.pdf.PdfRenderer
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.SystemClock
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.roundToInt

internal data class MediaInput(val path: String, val kind: String)
internal data class PreparedMedia(val inputs: List<MediaInput>, val note: String)

internal fun attachmentFile(context: Context, path: String): File {
    val source = File(path).canonicalFile
    val roots = listOf(File(context.filesDir, "attachments"), File(context.cacheDir, "attachments"))
    require(roots.any { source.path.startsWith(it.canonicalPath + File.separator) }) {
        "Select the attachment again with the file picker."
    }
    require(source.isFile && source.length() in 1..(25L * 1024 * 1024)) {
        "Select a nonempty attachment up to 25 MB."
    }
    return source
}

internal class OfflineMedia(private val context: Context) {
    companion object {
        private const val AUDIO_SECONDS = 20
        private const val CODEC_TIMEOUT_MS = 10_000L
    }

    fun <T> use(path: String, kind: String, audioSupported: Boolean, action: (PreparedMedia) -> T): T {
        val source = attachmentFile(context, path)
        val directory = File(context.cacheDir, "media-${UUID.randomUUID()}")
        check(directory.mkdir()) { "Could not create temporary media storage." }
        try {
            checkCancelled()
            val media = when (kind) {
                "image" -> {
                    val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(source)) { decoder, info, _ ->
                        val size = info.size
                        val scale = minOf(1.0, 640.0 / maxOf(size.width, size.height))
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                        decoder.setTargetSize(
                            (size.width * scale).roundToInt().coerceAtLeast(1),
                            (size.height * scale).roundToInt().coerceAtLeast(1),
                        )
                    }
                    PreparedMedia(listOf(writeFrame(bitmap, directory, 0)), "One image is available.")
                }
                "audio" -> {
                    val wav = decodeAudio(source, directory)
                        ?: error("This file has no audio track Android can open.")
                    PreparedMedia(listOf(wav), "Use the available audio excerpt, up to the first 20 seconds.")
                }
                "video" -> prepareVideo(source, directory, audioSupported)
                "pdf" -> preparePdf(source, directory)
                else -> error("Unsupported media type.")
            }
            checkCancelled()
            return action(media)
        } finally {
            directory.listFiles()?.forEach { it.delete() }
            directory.delete()
        }
    }

    private fun preparePdf(source: File, directory: File): PreparedMedia {
        val frames = mutableListOf<MediaInput>()
        val pageCount = ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                require(renderer.pageCount > 0) { "The PDF has no pages." }
                repeat(minOf(3, renderer.pageCount)) { index ->
                    checkCancelled()
                    renderer.openPage(index).use { page ->
                        val scale = 640.0 / maxOf(page.width, page.height)
                        val bitmap = Bitmap.createBitmap(
                            (page.width * scale).roundToInt().coerceAtLeast(1),
                            (page.height * scale).roundToInt().coerceAtLeast(1),
                            Bitmap.Config.ARGB_8888,
                        )
                        try {
                            bitmap.eraseColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        } catch (error: Throwable) {
                            bitmap.recycle()
                            throw error
                        }
                        frames += writeFrame(bitmap, directory, index)
                    }
                }
                renderer.pageCount
            }
        }
        return PreparedMedia(frames, "PDF page images 1 through ${frames.size} of $pageCount, in order.")
    }

    private fun prepareVideo(source: File, directory: File, audioSupported: Boolean): PreparedMedia {
        val images = mutableListOf<MediaInput>()
        val times = mutableListOf<Long>()
        MediaMetadataRetriever().use { reader ->
            reader.setDataSource(source.path)
            val durationMs = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.coerceIn(0, Long.MAX_VALUE / 1000) ?: 0L
            val sampleTimes = if (durationMs <= 1_000) listOf(durationMs / 2)
                else listOf(durationMs / 6, durationMs / 2, durationMs - durationMs / 6)
            for (timeMs in sampleTimes) {
                checkCancelled()
                val frame = reader.getScaledFrameAtTime(
                    timeMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST, 448, 448,
                ) ?: continue
                images += writeFrame(frame, directory, images.size)
                times += timeMs
            }
        }
        check(images.isNotEmpty()) { "Android could not decode a frame from this video." }
        val audio = if (audioSupported) {
            try {
                decodeAudio(source, directory)
            } catch (_: Exception) {
                checkCancelled()
                null
            }
        } else null
        val timestamps = times.joinToString { "${it / 1000.0}s" }
        val sound = if (audio == null) "Audio is unavailable." else "Audio covers up to the first 20 seconds."
        return PreparedMedia(images + listOfNotNull(audio), "Sampled video frames at $timestamps. $sound")
    }

    private fun writeFrame(bitmap: Bitmap, directory: File, index: Int): MediaInput {
        val file = File(directory, "frame-$index.jpg")
        try {
            file.outputStream().use {
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)) { "Could not prepare the image." }
            }
        } finally {
            bitmap.recycle()
        }
        return MediaInput(file.path, "image")
    }

    private fun decodeAudio(source: File, directory: File): MediaInput? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(source.path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            extractor.selectTrack(track)
            val input = extractor.getTrackFormat(track)
            val mime = requireNotNull(input.getString(MediaFormat.KEY_MIME))
            input.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            val decoder = MediaCodec.createDecoderByType(mime)
            try {
                decoder.configure(input, null, null, 0)
                decoder.start()
                val pcm = ByteArrayOutputStream()
                val info = MediaCodec.BufferInfo()
                var format = input
                var sampleRate = 0
                var channels = 0
                var inputDone = false
                var lastProgress = SystemClock.elapsedRealtime()
                while (true) {
                    checkCancelled()
                    check(SystemClock.elapsedRealtime() - lastProgress < CODEC_TIMEOUT_MS) {
                        "Android's audio decoder stopped responding."
                    }
                    if (!inputDone) {
                        val slot = decoder.dequeueInputBuffer(5_000)
                        if (slot >= 0) {
                            val buffer = requireNotNull(decoder.getInputBuffer(slot))
                            val size = extractor.readSampleData(buffer, 0)
                            inputDone = size < 0 || extractor.sampleTime >= AUDIO_SECONDS * 1_000_000L
                            if (inputDone) {
                                decoder.queueInputBuffer(slot, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            } else {
                                decoder.queueInputBuffer(slot, 0, size, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                            lastProgress = SystemClock.elapsedRealtime()
                        }
                    }
                    val slot = decoder.dequeueOutputBuffer(info, 5_000)
                    if (slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        format = decoder.outputFormat
                        lastProgress = SystemClock.elapsedRealtime()
                    } else if (slot >= 0) {
                        val finished = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        try {
                            if (info.size > 0) {
                                val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                val count = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                val encoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING))
                                    format.getInteger(MediaFormat.KEY_PCM_ENCODING) else AudioFormat.ENCODING_PCM_16BIT
                                require(rate in 8_000..192_000 && count in 1..8 &&
                                    (encoding == AudioFormat.ENCODING_PCM_16BIT || encoding == AudioFormat.ENCODING_PCM_FLOAT)) {
                                    "Unsupported decoded audio format."
                                }
                                require(pcm.size() == 0 || (sampleRate == rate && channels == count)) {
                                    "The audio format changes within this clip."
                                }
                                sampleRate = rate
                                channels = count
                                val buffer = requireNotNull(decoder.getOutputBuffer(slot)).order(ByteOrder.nativeOrder())
                                buffer.limit(info.offset + info.size)
                                buffer.position(info.offset)
                                val floatPcm = encoding == AudioFormat.ENCODING_PCM_FLOAT
                                val frameBytes = channels * if (floatPcm) 4 else 2
                                while (buffer.remaining() >= frameBytes && pcm.size() < sampleRate * AUDIO_SECONDS * 2) {
                                    var sum = 0
                                    repeat(channels) {
                                        sum += if (floatPcm) (buffer.float.coerceIn(-1f, 1f) * 32767).toInt()
                                            else buffer.short.toInt()
                                    }
                                    val mono = sum / channels
                                    pcm.write(mono and 255)
                                    pcm.write((mono shr 8) and 255)
                                }
                            }
                        } finally {
                            decoder.releaseOutputBuffer(slot, false)
                        }
                        lastProgress = SystemClock.elapsedRealtime()
                        if (finished || (sampleRate > 0 && pcm.size() >= sampleRate * AUDIO_SECONDS * 2)) break
                    }
                }
                if (pcm.size() == 0) return null
                return writeWave(directory, pcm, sampleRate)
            } finally {
                decoder.release()
            }
        } finally {
            extractor.release()
        }
    }

    private fun writeWave(directory: File, pcm: ByteArrayOutputStream, sampleRate: Int): MediaInput {
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII)).putInt(36 + pcm.size())
        header.put("WAVEfmt ".toByteArray(Charsets.US_ASCII)).putInt(16)
        header.putShort(1).putShort(1).putInt(sampleRate).putInt(sampleRate * 2)
        header.putShort(2).putShort(16).put("data".toByteArray(Charsets.US_ASCII)).putInt(pcm.size())
        val file = File(directory, "audio.wav")
        file.outputStream().use { output ->
            output.write(header.array())
            pcm.writeTo(output)
        }
        return MediaInput(file.path, "audio")
    }

    private fun checkCancelled() {
        check(!LocalLlamaBridge.nativeIsCancelled()) { "Generation cancelled." }
    }
}
