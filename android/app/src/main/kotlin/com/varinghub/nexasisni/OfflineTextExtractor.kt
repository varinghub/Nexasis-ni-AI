package com.varinghub.nexasisni

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.exifinterface.media.ExifInterface
import com.googlecode.tesseract.android.TessBaseAPI
import java.io.File

/** Bundled, open-source English OCR. No remote APIs or runtime downloads. */
class OfflineTextExtractor(private val context: Context) {
    fun extract(path: String, pdf: Boolean): Map<String, Any> {
        val file = File(path)
        val attachmentRoots = listOf(File(context.filesDir, "attachments"), context.cacheDir)
        require(attachmentRoots.any { file.canonicalPath.startsWith(it.canonicalPath + File.separator) }) {
            "Attachment must be selected using the file picker."
        }
        require(file.isFile && file.length() in 1..(25L * 1024 * 1024)) { "Select a nonempty image/PDF smaller than 25 MB." }
        val root = File(context.filesDir, "ocr")
        val model = File(root, "tessdata/eng.traineddata")
        if (!model.isFile) {
            model.parentFile!!.mkdirs()
            val temporary = File(model.parentFile, "eng.part")
            try {
                context.assets.open("tessdata/eng.traineddata").use { input -> temporary.outputStream().use { input.copyTo(it) } }
                check(temporary.renameTo(model)) { "Could not install bundled OCR data." }
            } finally { temporary.delete() }
        }
        val api = TessBaseAPI()
        try {
            check(api.init(root.absolutePath, "eng")) { "Bundled OCR could not initialize." }
            api.pageSegMode = TessBaseAPI.PageSegMode.PSM_AUTO
            if (!pdf) {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                require(bounds.outWidth > 0 && bounds.outHeight > 0) { "Unsupported or corrupt image." }
                var sample = 1
                while (bounds.outWidth / sample > 2400 || bounds.outHeight / sample > 2400) sample *= 2
                var bitmap = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample; inPreferredConfig = Bitmap.Config.ARGB_8888 })
                    ?: error("Image could not be decoded.")
                try {
                    val exif = ExifInterface(path)
                    val matrix = Matrix()
                    if (exif.isFlipped) matrix.postScale(-1f, 1f)
                    matrix.postRotate(exif.rotationDegrees.toFloat())
                    if (!matrix.isIdentity) {
                        val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
                        if (rotated !== bitmap) { bitmap.recycle(); bitmap = rotated }
                    }
                    api.setImage(bitmap)
                    return mapOf("text" to api.utF8Text.orEmpty(), "pagesProcessed" to 1)
                } finally { bitmap.recycle() }
            }
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                PdfRenderer(descriptor).use { renderer ->
                    require(renderer.pageCount in 1..5) { "Offline PDF OCR supports up to 5 pages. Split this PDF first; no pages were sent." }
                    val text = StringBuilder()
                    for (index in 0 until renderer.pageCount) {
                        renderer.openPage(index).use { page ->
                            val scale = minOf(2f, 2000f / maxOf(page.width, page.height))
                            val bitmap = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()), maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
                            try {
                                bitmap.eraseColor(Color.WHITE)
                                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                api.setImage(bitmap)
                                text.append("\n[Page ${index + 1}]\n").append(api.utF8Text.orEmpty())
                                api.clear()
                                require(text.length <= 100000) { "Extracted PDF text is too long. Select fewer pages." }
                            } finally { bitmap.recycle() }
                        }
                    }
                    return mapOf("text" to text.toString(), "pagesProcessed" to renderer.pageCount)
                }
            }
        } finally { api.recycle() }
    }
}
