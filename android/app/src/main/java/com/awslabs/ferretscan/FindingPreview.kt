// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AndroidColor
import android.graphics.ImageDecoder
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Where a results row came from, and handles to what can be drawn of it.
 *
 * Handles only. Nothing here holds a byte of the file: the picture is decoded by
 * [RowSourceHeader] while it is on screen and dropped when it leaves, so this can sit in
 * the ViewModel for the session without holding scan content.
 */
data class RowSource(
    /** The place in words ("Downloads › Taxes"), already sanitized; null when unknown. */
    val place: String?,
    /** The photo(s) behind a `photo:` row. Several when photos share the row's text. */
    val pictures: List<Uri> = emptyList(),
    /** Those photos' file names ("IMG_2041.jpg"), sanitized; empty when unknown. */
    val fileNames: List<String> = emptyList(),
    /** The document behind a file row. */
    val document: DocumentRef? = null,
)

/** The user's original document: a SAF handle, or a real path. Opened read-only. */
data class DocumentRef(val name: String, val uri: Uri? = null, val file: File? = null)

/** What the preview can draw for a document, decided by its name (the engine's own call is per check). */
internal enum class PreviewKind { IMAGE, PDF, TEXT, NONE }

internal object PreviewSupport {
    private val IMAGE = setOf("jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif")
    private val TEXT = setOf(
        "txt", "csv", "tsv", "md", "log", "json", "xml", "yaml", "yml", "ini", "conf", "cfg",
        "env", "properties", "toml", "html", "htm", "sql", "sh", "py", "js", "ts", "kt", "java",
        "swift", "go", "rb", "pem", "key", "vcf", "ics", "rtf",
    )

    fun kindOf(name: String): PreviewKind {
        val ext = name.substringAfterLast('.', "").lowercase()
        return when {
            ext in IMAGE -> PreviewKind.IMAGE
            ext == "pdf" -> PreviewKind.PDF
            ext in TEXT -> PreviewKind.TEXT
            else -> PreviewKind.NONE
        }
    }

    /** At most this much text is read: enough to find the value, bounded for a 2 GB log. */
    const val TEXT_BYTES = 64 * 1024

    /** At most this many PDF pages are drawn; a 400-page statement would exhaust memory. */
    const val PDF_PAGES = 5

    /** The longest edge a decoded picture may have. A 50 MP photo is 8160 px. */
    const val MAX_EDGE_PX = 2048

    /**
     * Text for display: each line through [displaySafe], so a bidi override or a control
     * character in the file cannot rearrange what is drawn. Line breaks are kept, which
     * [displaySafe] alone would turn into spaces.
     */
    fun displayText(raw: String): String = raw.lines().joinToString("\n") { it.displaySafe }

    fun truncatedNote(shown: Int, total: Int): String? =
        if (total > shown) "Showing the first $shown of $total pages." else null
}

/**
 * The top of a findings screen: where the file is, then (while the screen's values are
 * revealed) the file itself.
 *
 * The preview follows the screen's reveal rule because it IS the sensitive data: a photo
 * of a card shows the card number, a text file shows the key. So it is drawn only while
 * [revealed], from the original read-only, and released the moment the values are hidden
 * (Hide, leaving the screen, the app going to the background — each of which flips
 * [revealed]). Nothing is written to disk and nothing is handed to another app, so the
 * scan stays read-only (SPEC §4) and FLAG_SECURE covers it like every other value.
 */
@Composable
fun RowSourceHeader(source: RowSource, revealed: Boolean, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (source.fileNames.isNotEmpty()) {
            val names = source.fileNames.joinToString(", ")
            Row(verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.semantics { contentDescription = "File: $names" }) {
                Icon(Icons.Default.Image, contentDescription = null, modifier = Modifier.size(16.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(names, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        source.place?.let { place ->
            Row(verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.semantics { contentDescription = "Location: $place" }) {
                Icon(Icons.Default.Folder, contentDescription = null, modifier = Modifier.size(16.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(place, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        when {
            source.pictures.isNotEmpty() -> PhotoPreview(source.pictures, revealed)
            source.document != null -> DocumentPreview(source.document, revealed)
        }
    }
}

@Composable
private fun PhotoPreview(pictures: List<Uri>, revealed: Boolean) {
    if (!revealed) {
        HiddenPlaceholder(PreviewText.PHOTO_HIDDEN_TITLE, PreviewText.PHOTO_HIDDEN_REASON)
        return
    }
    PreviewText.sharedRow(pictures.size)?.let {
        Text(it, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    pictures.forEach { uri -> LoadedPicture(key = uri) { ctx -> decodeImage(ctx, uri = uri) } }
}

@Composable
private fun DocumentPreview(doc: DocumentRef, revealed: Boolean) {
    val kind = remember(doc.name) { PreviewSupport.kindOf(doc.name) }
    if (kind == PreviewKind.NONE) return   // nothing to promise, so no placeholder either
    if (!revealed) {
        HiddenPlaceholder(PreviewText.DOCUMENT_HIDDEN_TITLE, PreviewText.DOCUMENT_HIDDEN_REASON)
        return
    }
    when (kind) {
        PreviewKind.IMAGE -> LoadedPicture(key = doc) { ctx -> decodeImage(ctx, doc.uri, doc.file) }
        PreviewKind.PDF -> PdfPreview(doc)
        PreviewKind.TEXT -> TextPreview(doc)
        PreviewKind.NONE -> Unit
    }
}

/** Shown in place of the file while the values are masked. Draws nothing from the file. */
@Composable
private fun HiddenPlaceholder(title: String, reason: String) {
    Surface(color = MaterialTheme.colorScheme.surfaceVariant, shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Default.VisibilityOff, contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(title, style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(reason, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun Unavailable() {
    Text(PreviewText.UNAVAILABLE, style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun Loading() {
    Box(Modifier.fillMaxWidth().heightIn(min = 120.dp), Alignment.Center) {
        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
    }
}

/**
 * One decoded picture, loaded off the main thread while composed and released when this
 * leaves composition (which is what un-revealing does). [load] returns null for a file
 * that could not be read; that is said, never drawn as an empty frame.
 */
@Composable
private fun LoadedPicture(key: Any, load: (Context) -> Bitmap?) {
    val ctx = LocalContext.current
    val state by produceState<Result<Bitmap?>?>(null, key) {
        value = withContext(Dispatchers.IO) { runCatching { load(ctx) } }
    }
    when (val r = state) {
        null -> Loading()
        else -> r.getOrNull()?.let { ZoomableBitmap(it) } ?: Unavailable()
    }
}

/**
 * A picture that pinches larger and springs back, like the photo screen on iOS. Only a
 * two-finger gesture is taken, so one finger still scrolls the findings list under it.
 */
@Composable
private fun ZoomableBitmap(bitmap: Bitmap, description: String = "Preview") {
    var scale by remember { mutableFloatStateOf(1f) }
    var origin by remember { mutableStateOf(TransformOrigin.Center) }
    var size by remember { mutableStateOf(IntSize.Zero) }
    val image = remember(bitmap) { bitmap.asImageBitmap() }
    Image(
        bitmap = image,
        contentDescription = description,
        contentScale = ContentScale.Fit,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 520.dp)
            .clip(RoundedCornerShape(12.dp))
            .onSizeChanged { size = it }
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent()
                        if (event.changes.count { it.pressed } >= 2) {
                            scale = (scale * event.calculateZoom()).coerceIn(1f, 5f)
                            val c: Offset = event.calculateCentroid()
                            if (size.width > 0 && size.height > 0) {
                                origin = TransformOrigin(c.x / size.width, c.y / size.height)
                            }
                            event.changes.forEach { it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                    scale = 1f
                }
            }
            .graphicsLayer {
                scaleX = scale; scaleY = scale; transformOrigin = origin
            },
    )
}

@Composable
private fun PdfPreview(doc: DocumentRef) {
    val ctx = LocalContext.current
    val state by produceState<Result<Pair<List<Bitmap>, Int>>?>(null, doc) {
        value = withContext(Dispatchers.IO) { runCatching { renderPdf(ctx, doc) } }
    }
    when (val r = state) {
        null -> Loading()
        else -> {
            val (pages, total) = r.getOrNull() ?: run { Unavailable(); return }
            if (pages.isEmpty()) { Unavailable(); return }
            PreviewSupport.truncatedNote(pages.size, total)?.let {
                Text(it, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            pages.forEachIndexed { i, page -> ZoomableBitmap(page, "Page ${i + 1}") }
        }
    }
}

@Composable
private fun TextPreview(doc: DocumentRef) {
    val ctx = LocalContext.current
    val state by produceState<Result<Pair<String, Boolean>>?>(null, doc) {
        value = withContext(Dispatchers.IO) { runCatching { readText(ctx, doc) } }
    }
    when (val r = state) {
        null -> Loading()
        else -> {
            val (text, truncated) = r.getOrNull() ?: run { Unavailable(); return }
            Surface(color = MaterialTheme.colorScheme.surfaceVariant, shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    // Wide lines scroll sideways rather than wrapping, so a CSV keeps its columns.
                    Text(text, fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.heightIn(max = 480.dp)
                            .horizontalScroll(rememberScrollState()))
                    if (truncated) {
                        Text("Showing the first ${PreviewSupport.TEXT_BYTES / 1024} KB.",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 8.dp))
                    }
                }
            }
        }
    }
}

// MARK: - Reading the original, read-only

private fun openForRead(ctx: Context, uri: Uri?, file: File?): ParcelFileDescriptor? = when {
    uri != null -> ctx.contentResolver.openFileDescriptor(uri, "r")
    file != null -> ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    else -> null
}

/** Decode at most [PreviewSupport.MAX_EDGE_PX] on the long edge, upright (EXIF applied). */
private fun decodeImage(ctx: Context, uri: Uri? = null, file: File? = null): Bitmap? {
    val max = PreviewSupport.MAX_EDGE_PX
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        val source = when {
            uri != null -> ImageDecoder.createSource(ctx.contentResolver, uri)
            file != null -> ImageDecoder.createSource(file)
            else -> return null
        }
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            val w = info.size.width; val h = info.size.height
            val longest = maxOf(w, h)
            if (longest > max) {
                val f = max.toFloat() / longest
                decoder.setTargetSize((w * f).toInt().coerceAtLeast(1), (h * f).toInt().coerceAtLeast(1))
            }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
    }
    // API 26–27: sample down by a power of two. EXIF rotation is not applied here.
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    openForRead(ctx, uri, file)?.use { BitmapFactory.decodeFileDescriptor(it.fileDescriptor, null, bounds) }
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > max) sample *= 2
    val opts = BitmapFactory.Options().apply { inSampleSize = sample }
    return openForRead(ctx, uri, file)?.use { BitmapFactory.decodeFileDescriptor(it.fileDescriptor, null, opts) }
}

private fun renderPdf(ctx: Context, doc: DocumentRef): Pair<List<Bitmap>, Int> {
    val fd = openForRead(ctx, doc.uri, doc.file) ?: return emptyList<Bitmap>() to 0
    // PdfRenderer needs a seekable descriptor; a streaming provider's pipe throws here,
    // which the caller shows as "can't be shown" rather than as an empty preview.
    // Closed by hand: PdfRenderer and its Page are AutoCloseable only on newer API levels.
    val renderer = try { PdfRenderer(fd) } catch (e: Exception) { fd.close(); throw e }
    try {
        val count = renderer.pageCount
        val pages = (0 until minOf(count, PreviewSupport.PDF_PAGES)).map { i ->
            val page = renderer.openPage(i)
            try {
                val scale = (1080f / page.width).coerceAtMost(3f)
                val bmp = Bitmap.createBitmap(
                    (page.width * scale).toInt().coerceAtLeast(1),
                    (page.height * scale).toInt().coerceAtLeast(1),
                    Bitmap.Config.ARGB_8888,
                )
                bmp.eraseColor(AndroidColor.WHITE)   // a PDF page is transparent where unprinted
                page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                bmp
            } finally {
                page.close()
            }
        }
        return pages to count
    } finally {
        renderer.close()   // also closes fd
    }
}

private fun readText(ctx: Context, doc: DocumentRef): Pair<String, Boolean> {
    val stream = when {
        doc.uri != null -> ctx.contentResolver.openInputStream(doc.uri)
        doc.file != null -> doc.file.inputStream()
        else -> null
    } ?: error("unreadable")
    val bytes = stream.use { input ->
        val buf = ByteArray(PreviewSupport.TEXT_BYTES + 1)
        var n = 0
        while (n < buf.size) {
            val r = input.read(buf, n, buf.size - n)
            if (r < 0) break
            n += r
        }
        buf.copyOf(n)
    }
    val truncated = bytes.size > PreviewSupport.TEXT_BYTES
    val text = String(bytes, 0, minOf(bytes.size, PreviewSupport.TEXT_BYTES), Charsets.UTF_8)
    return PreviewSupport.displayText(text) to truncated
}
