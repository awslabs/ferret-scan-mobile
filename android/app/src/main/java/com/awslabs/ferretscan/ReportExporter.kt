// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import java.io.OutputStream
import java.text.DateFormat
import java.util.Date

/**
 * Exports the current scan as a PDF or CSV report and writes it through the Storage
 * Access Framework (Save to Files / Drive / etc). The Android side of iOS's
 * `ReportGenerator` + share sheet; the pure formatting lives in [ReportBuilder].
 *
 * Two things this deliberately does NOT do: it never touches raw values (it only
 * consumes what [ReportBuilder] emits, which is masked-only — SPEC §7), and it does
 * NOT take a persistable URI grant on the created document. The one-shot write grant
 * the picker returns is enough; a persisted grant would be reaped by
 * [ScanViewModel.reconcilePersistedGrants] on the next launch anyway.
 */
object ReportExporter {

    enum class Format(val label: String, val mime: String, val extension: String) {
        PDF("PDF report", "application/pdf", "pdf"),
        CSV("CSV data", "text/csv", "csv"),
    }

    /** MEDIUM date + SHORT time, matching the rest of the app (e.g. "Jul 20, 2026, 3:45 PM"). */
    private fun dateLine(nowMillis: Long): String =
        DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(nowMillis))

    /** The suggested filename the SAF create dialog is seeded with. */
    fun suggestedName(folderName: String, format: Format): String =
        "${ReportBuilder.fileStem(folderName)}.${format.extension}"

    /**
     * Write the report of [format] to [out]. Returns true on success. Callers pass
     * an already-flattened, masked-only findings list plus the header summary.
     */
    fun write(
        format: Format,
        summary: ReportBuilder.Summary,
        findings: List<FlatFinding>,
        nowMillis: Long,
        out: OutputStream,
    ): Boolean = runCatching {
        when (format) {
            Format.CSV -> out.write(
                ReportBuilder.csv(findings, summary.incompleteFiles, summary.coverageCaveat)
                    .toByteArray(Charsets.UTF_8),
            )
            Format.PDF -> writePdf(ReportBuilder.pdf(summary, findings, dateLine(nowMillis)), out)
        }
        out.flush()
    }.isSuccess

    // --- PDF rendering (US Letter, 50pt margin), mirroring iOS ReportGenerator ---

    private const val PAGE_W = 612    // 8.5in * 72
    private const val PAGE_H = 792    // 11in * 72
    private const val MARGIN = 50f

    private fun writePdf(model: ReportBuilder.PdfModel, out: OutputStream) {
        val doc = PdfDocument()
        val ctx = PdfContext(doc)
        ctx.newPage()

        // Header.
        ctx.text(model.title, size = 22f, bold = true)
        ctx.gap(6f)
        ctx.text("Folder: ${model.folderName}", size = 12f, gray = true)
        ctx.text(model.dateLine, size = 12f, gray = true)
        ctx.gap(14f)

        // Summary.
        ctx.text("Summary", size = 16f, bold = true)
        ctx.gap(2f)
        ctx.text(model.summaryLine, size = 12f, gray = true)
        ctx.gap(18f)

        // The partial-scan caveat, ABOVE the findings: a reader who stops after the
        // summary must still see that the scan was incomplete. Drawn in the amber the
        // on-screen notice uses rather than green, for the same reason.
        if (model.incompleteNote != null) {
            ctx.text("Incomplete", size = 16f, bold = true)
            ctx.gap(2f)
            ctx.text(model.incompleteNote, size = 12f, gray = true)
            model.incompleteLines.forEach { line ->
                ctx.ensureRoom(24f)
                ctx.text("  $line", size = 10f, gray = true)
            }
            ctx.gap(18f)
        }

        if (model.emptyMessage != null) {
            ctx.text(model.emptyMessage, size = 12f, green = true)
        } else {
            ctx.text("Findings by File", size = 16f, bold = true)
            ctx.gap(6f)
            model.groups.forEach { group ->
                ctx.ensureRoom(60f)
                ctx.text(group.fileName, size = 11f, bold = true)
                group.findings.forEach { r ->
                    ctx.ensureRoom(20f)
                    ctx.text("  " + ReportBuilder.pdfFindingLine(r), size = 10f, gray = true)
                }
                ctx.gap(8f)
            }
        }

        ctx.finishPage()
        doc.writeTo(out)
        doc.close()
    }

    /**
     * A tiny top-down layout cursor over a [PdfDocument]: [text] draws one line and
     * advances; [ensureRoom]/[newPage] handle manual pagination (Android's
     * PdfDocument has no auto-flow). Kept private to the exporter.
     */
    private class PdfContext(val doc: PdfDocument) {
        private var page: PdfDocument.Page? = null
        private var pageNumber = 1
        private var y = MARGIN
        private val paint = Paint().apply { isAntiAlias = true }

        fun newPage() {
            val info = PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNumber).create()
            page = doc.startPage(info)
            y = MARGIN
            pageNumber++
        }

        fun finishPage() {
            page?.let { doc.finishPage(it) }
            page = null
        }

        /** Start a fresh page if fewer than [needed] points remain before the margin. */
        fun ensureRoom(needed: Float) {
            if (y + needed > PAGE_H - MARGIN) {
                finishPage()
                newPage()
            }
        }

        fun gap(points: Float) { y += points }

        fun text(s: String, size: Float, bold: Boolean = false, gray: Boolean = false, green: Boolean = false) {
            ensureRoom(size + 6f)
            paint.textSize = size
            paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            paint.color = when {
                green -> 0xFF2E7D32.toInt()   // success green (BrandSuccess-ish; PDF is theme-independent)
                gray -> 0xFF666666.toInt()
                else -> 0xFF000000.toInt()
            }
            y += size                          // baseline sits `size` below the current top
            page?.canvas?.drawText(s, MARGIN, y, paint)
            y += 6f                             // line spacing
        }
    }
}

/**
 * The Export affordance: an overflow menu item (or button) that, when tapped, opens
 * a small format chooser (PDF / CSV) and then the system's Save-to-Files dialog for
 * the chosen format. Two `CreateDocument` launchers are registered up-front (one per
 * MIME) so the chooser can fire the right one. Reports the outcome via [onResult].
 *
 * The findings + summary are captured lazily via [dataProvider] at the moment the
 * user picks a format, so the export always reflects the latest scan state.
 */
@Composable
fun rememberReportExport(
    dataProvider: () -> Pair<ReportBuilder.Summary, List<FlatFinding>>,
    nowProvider: () -> Long,
    onResult: (String) -> Unit,
): ReportExportController {
    val context = LocalContext.current

    // The format is bound PER-LAUNCHER, not tracked in shared state: the
    // Activity Result API can re-deliver a create-document result after the app
    // process was killed while the SAF save dialog was foregrounded, and on that
    // recreation any remembered "pending format" would be lost. Binding the format
    // into each launcher's own callback makes the fired callback authoritative, so
    // a CSV pick always writes CSV bytes into the .csv document even across death.
    fun handleUri(format: ReportExporter.Format, uri: Uri?) {
        if (uri == null) {
            // User backed out of the save dialog — silent, no error.
            return
        }
        val (summary, findings) = dataProvider()
        val ok = runCatching {
            // "wt" truncates the document first: the suggested filename is
            // deterministic (no timestamp), so re-exporting over an existing file is
            // routine — without truncation a shorter new report would leave stale
            // trailing bytes from the old one.
            context.contentResolver.openOutputStream(uri, "wt")?.use { os: OutputStream ->
                ReportExporter.write(format, summary, findings, nowProvider(), os)
            } ?: false
        }.getOrDefault(false)
        // Which format was exported, only on success (a failed write is not a use of
        // the feature). One flag per format, matching iOS's two call sites — no file
        // name, no destination URI, no counts.
        if (ok) {
            Telemetry.send(
                Telemetry.Event.REPORT_EXPORTED,
                listOf(
                    when (format) {
                        ReportExporter.Format.PDF -> Telemetry.Param.Flag(Telemetry.FlagKey.PDF, true)
                        ReportExporter.Format.CSV -> Telemetry.Param.Flag(Telemetry.FlagKey.CSV, true)
                    },
                ),
            )
        }
        onResult(if (ok) "Exported ${format.label}" else "Export failed — try again")
    }

    val pdfLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(ReportExporter.Format.PDF.mime)
    ) { uri -> handleUri(ReportExporter.Format.PDF, uri) }
    val csvLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(ReportExporter.Format.CSV.mime)
    ) { uri -> handleUri(ReportExporter.Format.CSV, uri) }

    return remember(pdfLauncher, csvLauncher) {
        ReportExportController { format ->
            val folder = dataProvider().first.folderName
            val name = ReportExporter.suggestedName(folder, format)
            when (format) {
                ReportExporter.Format.PDF -> pdfLauncher.launch(name)
                ReportExporter.Format.CSV -> csvLauncher.launch(name)
            }
        }
    }
}

/** Handle returned by [rememberReportExport]; call [start] with the chosen format. */
class ReportExportController(val start: (ReportExporter.Format) -> Unit)

/** The two-item format-chooser menu, anchored to an Export icon/button. */
@Composable
fun ExportFormatMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    onPick: (ReportExporter.Format) -> Unit,
) {
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        DropdownMenuItem(
            text = { Text(ReportExporter.Format.PDF.label) },
            leadingIcon = { Icon(Icons.Default.Description, contentDescription = null) },
            onClick = { onDismiss(); onPick(ReportExporter.Format.PDF) },
        )
        DropdownMenuItem(
            text = { Text(ReportExporter.Format.CSV.label) },
            leadingIcon = { Icon(Icons.Default.GridOn, contentDescription = null) },
            onClick = { onDismiss(); onPick(ReportExporter.Format.CSV) },
        )
    }
}

/**
 * A self-contained top-bar Export action: a share icon that opens the format
 * chooser, wired to a [rememberReportExport] controller. Drop it into any screen's
 * `TopAppBar` actions; it captures the export data lazily via [dataProvider] so it
 * always reflects the latest scan state. [onMessage] surfaces the outcome (host
 * shows it in the root snackbar).
 */
@Composable
fun ExportAction(
    dataProvider: () -> Pair<ReportBuilder.Summary, List<FlatFinding>>,
    onMessage: (String) -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }
    val controller = rememberReportExport(
        dataProvider = dataProvider,
        nowProvider = { System.currentTimeMillis() },
        onResult = onMessage,
    )
    IconButton(onClick = { menuOpen = true }) {
        Icon(Icons.Default.IosShare, contentDescription = "Export report")
    }
    ExportFormatMenu(
        expanded = menuOpen,
        onDismiss = { menuOpen = false },
        onPick = { controller.start(it) },
    )
}

/**
 * Build the export payload (header summary + masked-only flattened findings) from
 * the current [ScanUiState]. Uses [ScanUiState.visibleFindingsByPath] so the export
 * honors the user's hide-low-confidence setting, exactly like every on-screen
 * surface. Never reads raw values — [FindingsOrganizer.flatten] carries the
 * [Finding]s, and [ReportBuilder] projects only masked fields off them.
 */
fun exportDataFrom(
    state: ScanUiState,
    coverage: CoverageInfo,
): Pair<ReportBuilder.Summary, List<FlatFinding>> {
    // Files the engine could not fully read. Taken from visibleFindingsByPath like
    // every other export number — it is a mapValues over the real results, so a file
    // with zero findings is still present as a key and does not fall out here.
    // Ordered by the document list so the report follows the same order as the UI.
    val incomplete = state.documents.mapNotNull { doc ->
        state.visibleFindingsByPath[doc.path]
            // notFullyExamined, not `incomplete`: a file whose scan ERRORED arrives with a
            // non-empty error, `incomplete = false` and zero findings (the facade sets
            // fr.Error and never touches fr.Incomplete), so keying on `incomplete` left it
            // out of this list entirely — and because the clean claim is gated on the list
            // being empty, the PDF then printed "No sensitive data found." over a folder
            // where a file's scan had failed. Same false-clean class as the on-screen
            // surfaces, one layer along.
            ?.takeIf { it.notFullyExamined }
            ?.let {
                // coverageExplanation, not incompleteReason: the prose line embeds the
                // absolute path of the app's scratch copy plus engine vocabulary, and a PDF
                // is shared. Deliberately does NOT fall back to `error`, which can embed
                // the same path — the file is listed either way, so the clean claim is
                // correctly suppressed, and ReportBuilder supplies the generic line.
                ReportBuilder.IncompleteFile(doc.name, it.coverageExplanation.orEmpty())
            }
    }
    val summary = ReportBuilder.Summary(
        folderName = state.folderName,
        filesScanned = state.documents.size,
        totalFindings = state.totalFindings,
        filesWithFindings = state.filesWithHits,
        highRisk = state.totalHigh,
        incompleteFiles = incomplete,
        // A stopped scan's report must not read as a finished one — see
        // ReportBuilder.Summary.stoppedEarly.
        stoppedEarly = state.wasCancelled,
        // state, not settings: the numbers above were filtered by state.sensitivity, so
        // the report must describe the same level that produced them.
        sensitivity = state.sensitivity,
        coverageCaveat = coverage.caveat,
    )
    val flat = FindingsOrganizer.flatten(state.documents, state.visibleFindingsByPath)
    return summary to flat
}
