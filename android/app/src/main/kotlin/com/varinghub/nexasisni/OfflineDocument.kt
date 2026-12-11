package com.varinghub.nexasisni

import android.content.Context
import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.util.zip.ZipEntry
import java.util.zip.ZipFile

internal class OfflineDocument(private val context: Context) {
    fun read(path: String, format: String): String {
        ZipFile(attachmentFile(context, path)).use { zip ->
            fun numbered(pattern: String): List<ZipEntry> {
                val matcher = Regex(pattern)
                return zip.entries().asSequence()
                    .mapNotNull { entry -> matcher.matchEntire(entry.name)?.let { it.groupValues[1].toIntOrNull()?.let { id -> id to entry } } }
                    .sortedBy { (id, _) -> id }.take(30).map { (_, entry) -> entry }.toList()
            }
            val entries = when (format) {
                "docx" -> listOfNotNull(zip.getEntry("word/document.xml"))
                "pptx" -> numbered("ppt/slides/slide([0-9]+)\\.xml")
                "xlsx" -> numbered("xl/worksheets/sheet([0-9]+)\\.xml")
                "odt", "odp", "ods" -> listOfNotNull(zip.getEntry("content.xml"))
                else -> error("Unsupported document format.")
            }
            require(entries.isNotEmpty()) { "This document has no readable content." }
            val output = StringBuilder()
            val strings = if (format == "xlsx") sharedStrings(zip) else emptyList()
            for ((index, entry) in entries.withIndex()) {
                if (output.length >= 6_000) break
                if (format == "pptx") output.append("\nSlide ${index + 1}\n")
                if (format == "xlsx") output.append("\nSheet ${index + 1}\n")
                walk(zip, entry) { parser ->
                    when {
                        format == "xlsx" && parser.eventType == XmlPullParser.START_TAG && parser.name == "c" -> {
                            val shared = parser.getAttributeValue(null, "t") == "s"
                            val depth = parser.depth
                            while (output.length < 6_000 && parser.next() != XmlPullParser.END_DOCUMENT &&
                                !(parser.eventType == XmlPullParser.END_TAG && parser.depth == depth)) {
                                if (parser.eventType == XmlPullParser.START_TAG && parser.name in arrayOf("v", "t")) {
                                    val value = parser.nextText()
                                    val text = if (shared) strings.getOrNull(value.toIntOrNull() ?: -1).orEmpty() else value
                                    output.append(text.take(1_000)).append('\t')
                                }
                            }
                        }
                        format == "xlsx" && parser.eventType == XmlPullParser.END_TAG && parser.name == "row" ->
                            output.append('\n')
                        format.startsWith("od") && parser.eventType == XmlPullParser.TEXT ->
                            output.append(parser.text.take(1_000))
                        parser.eventType == XmlPullParser.START_TAG && parser.name == "t" ->
                            output.append(parser.nextText().take(1_000))
                        parser.eventType == XmlPullParser.END_TAG && parser.name in arrayOf("p", "h") ->
                            output.append('\n')
                    }
                    output.length < 6_000
                }
            }
            return output.toString().take(6_000).trim()
        }
    }

    private fun sharedStrings(zip: ZipFile): List<String> {
        val entry = zip.getEntry("xl/sharedStrings.xml") ?: return emptyList()
        val strings = mutableListOf<String>()
        var value = StringBuilder()
        walk(zip, entry) { parser ->
            when {
                parser.eventType == XmlPullParser.START_TAG && parser.name == "si" -> value = StringBuilder()
                parser.eventType == XmlPullParser.START_TAG && parser.name == "t" ->
                    value.append(parser.nextText().take((1_000 - value.length).coerceAtLeast(0)))
                parser.eventType == XmlPullParser.END_TAG && parser.name == "si" -> strings.add(value.toString())
            }
            strings.size < 5_000
        }
        return strings
    }

    private fun walk(zip: ZipFile, entry: ZipEntry, visit: (XmlPullParser) -> Boolean) {
        require(entry.size in 0..(4L * 1024 * 1024)) {
            "A section of this document is too large for local extraction."
        }
        val bytes = zip.getInputStream(entry).use { it.readNBytes(4 * 1024 * 1024 + 1) }
        require(bytes.size <= 4 * 1024 * 1024) { "A section of this document is too large for local extraction." }
        val parser = Xml.newPullParser()
        parser.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false)
        parser.setInput(bytes.inputStream(), null)
        while (parser.next() != XmlPullParser.END_DOCUMENT) {
            if (!visit(parser)) break
        }
    }
}
