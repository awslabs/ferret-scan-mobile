// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import java.io.File
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/**
 * Bridges the Storage Access Framework to the Go finder's filesystem-path API,
 * one file at a time, so scanned plaintext never accumulates on disk.
 *
 * The iOS app hands the Go finder a real path from a security-scoped URL, because
 * on iOS a granted folder URL *is* a usable POSIX path. Android's SAF instead
 * yields opaque `content://` URIs with no filesystem path the Go engine can
 * os.Stat / filepath.Walk, so a file must be mirrored into the app cache before
 * the engine can read it.
 *
 * ## Security lifecycle
 *
 * A folder can hold hundreds of files, so this importer does NOT copy the whole
 * tree up front. Instead it [enumerate]s the tree into lightweight metadata
 * entries (name + size + a SAF handle — no bytes copied), and the caller
 * materializes exactly one file at a time via [importOne], scans it, then
 * [deleteMirror]s it before moving on. Peak on-disk plaintext is therefore ~one
 * file regardless of folder size, and [clearMirror] wipes the scratch directory
 * at session end.
 *
 * The scratch mirror lives under [Context.noBackupFilesDir] (not cacheDir): this
 * app-private location is explicitly excluded from Android backup/restore — a
 * belt-and-suspenders complement to android:allowBackup=false — and the engine
 * needs a real filesystem path to read (it cannot consume an EncryptedFile
 * stream), so app-layer encryption of the copy would only add a second plaintext
 * decrypt step for the same read window. Protection at rest is therefore the
 * platform's file-based encryption plus the tiny (~one file, immediately deleted)
 * exposure window, and screen capture of results is blocked by FLAG_SECURE.
 */
class SafImporter(private val context: Context) {

    internal companion object {
        // A SAF tree's *reported* depth is not bounded by real filesystem path
        // limits: a hostile or buggy DocumentsProvider (custom provider app, cloud
        // connector) can report tens of thousands of nested levels. [collect] is
        // self-recursive, so without a cap "Include subfolders" over such a tree
        // drives a StackOverflowError that crashes the scan coroutine (CWE-674).
        // No legitimate folder tree is anywhere near this deep, so we stop
        // descending past it and enumerate whatever was found above the cap.
        const val MAX_TREE_DEPTH = 100

        /**
         * Neutralize a SAF display name so it can't escape its dest directory. SAF
         * display names are untrusted (a hostile/buggy DocumentsProvider can report
         * anything — the same threat model MAX_TREE_DEPTH defends against): besides
         * the path separators, the traversal names "." and ".." (and the empty
         * string) must be rejected, since safe(".."), used as a directory name in
         * [collect], would otherwise resolve the mirror one level UP and escape the
         * scratch root. Replace both separators, then map the three traversal shapes
         * to "_". ([contains] also canonically re-checks containment as
         * defense-in-depth before any write/delete.)
         */
        internal fun safe(name: String): String {
            val stripped = name.replace(File.separatorChar, '_').replace('\\', '_')
            return when (stripped.trim()) { "", ".", ".." -> "_"; else -> stripped }
        }

        /**
         * True iff [f] canonically resolves to [root] or a location under it (i.e.
         * NOT outside the mirror). Canonicalizing collapses any `.`/`..` before the
         * prefix test, and comparing against `root + separator` (not the bare path)
         * means a sibling like `scan-import-tmp` can't satisfy the check by shared
         * prefix (A-5). A canonical-resolution failure (e.g. a broken symlink) fails
         * closed → not contained. Callers only ever pass child *file* paths (never the
         * root dir), so accepting the root itself is inert. Pure over [File]s so it is
         * unit-testable without a Context.
         */
        /** [SafImporter.singleTreePath] against an explicit [root], so it is unit-testable. */
        internal fun singleTreePath(root: File, cachePath: String, subdir: String): String {
            val prefix = File(root, safe(subdir)).absolutePath + File.separator
            if (!cachePath.startsWith(prefix)) return cachePath
            return root.absolutePath + File.separator + cachePath.removePrefix(prefix)
        }

        /** The inverse of [singleTreePath]: where a device scan mirrors [singlePath]. */
        internal fun deviceTreePath(root: File, singlePath: String, subdir: String): String {
            val prefix = root.absolutePath + File.separator
            if (!singlePath.startsWith(prefix)) return singlePath
            return File(root, safe(subdir)).absolutePath + File.separator + singlePath.removePrefix(prefix)
        }

        internal fun contains(root: File, f: File): Boolean = runCatching {
            val prefix = root.canonicalFile.path + File.separator
            (f.canonicalPath + File.separator).startsWith(prefix)
        }.getOrDefault(false)
    }

    /** Root of the scratch mirror (one file lives here at a time), outside backup. */
    private val mirrorRoot: File
        get() = File(context.noBackupFilesDir, "scan-import")

    /** One file discovered in the SAF tree: enough to display + materialize on demand. */
    data class Entry(
        /** The stable cache path this entry will occupy once materialized. */
        val cachePath: String,
        /** Original display name (e.g. "report.pdf"). */
        val displayName: String,
        /** SAF handle used to stream the bytes when the file is materialized. */
        val uri: Uri,
        /**
         * The subfolders between the picked folder and this file, outermost first, as
         * the provider named them ("Taxes", "2025"). Empty for a file at the top of the
         * tree. Display only, and UNTRUSTED like [displayName]: a provider chooses these
         * strings, so they are sanitized where they are drawn (`FindingSource`) and never
         * used to build a path. The cache path is built from [safe] names, not these.
         */
        val folders: List<String> = emptyList(),
    )

    /**
     * Walk the SAF tree at [treeUri] and return one [Entry] per regular file,
     * WITHOUT copying any bytes. [recursive] descends subfolders; [includeHidden]
     * includes dotfiles. Cache paths are assigned deterministically (mirroring the
     * relative tree layout) so display-name lookup stays stable across the scan.
     *
     * Does I/O (SAF metadata reads) — call from a background dispatcher. SUSPENDING and
     * COOPERATIVELY CANCELLABLE: the walk checks for cancellation per child, so Cancel
     * stops it promptly instead of after the whole tree has been enumerated.
     *
     * That matters more than it sounds. The caller holds `importLock` across this call,
     * so an uninterruptible walk did not merely ignore Cancel — it kept the import mutex
     * held for the full enumeration, and the next scan queued behind it.
     *
     * DELIBERATELY NOT CAPPED by breadth or total entries. Someone pointing this at a
     * whole device is a legitimate thing to want, and a cap would silently stop
     * enumerating partway — a false negative in a tool whose entire job is finding
     * things, which is worse than being slow. docs/threat-model.md D-1 already accepts
     * the unbounded walk on the grounds that it traverses the user's OWN locally-picked
     * folder, with no remote actor, and that the worst case is a slow scan. Being able
     * to stop it is what makes that acceptable, which is what this fixes.
     *
     * [MAX_TREE_DEPTH] stays, and is a different control: it stops a cyclic or
     * maliciously deep provider tree from overflowing the stack (CWE-674), which no
     * amount of user patience makes safe.
     */
    suspend fun enumerate(
        treeUri: Uri,
        recursive: Boolean,
        includeHidden: Boolean,
        // Set when several trees share one session (a device scan over every remembered
        // folder): each tree then mirrors under its own subdirectory, so two folders that both
        // hold a `report.pdf` cannot be handed the same cache path. Null keeps the single-tree
        // layout every other entry point (and every Insights record so far) uses.
        subdir: String? = null,
    ): List<Entry> {
        val tree = DocumentFile.fromTreeUri(context, treeUri) ?: return emptyList()
        val out = mutableListOf<Entry>()
        val used = HashSet<String>()
        val dest = subdir?.let { File(mirrorRoot, safe(it)) } ?: mirrorRoot
        collect(tree, dest, recursive, includeHidden, out, used)
        return out
    }

    /**
     * [cachePath] as the single-tree layout would have named it: the [subdir] prefix removed.
     *
     * Insights identifies a finding by its file path WITHIN a location, so a folder scanned on
     * its own and the same folder scanned as part of a device scan must record the same paths —
     * otherwise every finding in it would read as "new" on one and "cleaned up" on the other.
     * Paths not under [subdir] are returned unchanged.
     */
    fun singleTreePath(cachePath: String, subdir: String): String =
        singleTreePath(mirrorRoot, cachePath, subdir)

    /** [cachePath] as a device scan over several folders names it; see [deviceTreePath]. */
    fun deviceTreePath(singlePath: String, subdir: String): String =
        deviceTreePath(mirrorRoot, singlePath, subdir)

    /**
     * Materialize a single [entry]'s bytes into its cache path so the engine can
     * read it. Returns the real path on success, or null if the copy failed.
     *
     * Blocking / does I/O — call from a background dispatcher.
     */
    fun importOne(entry: Entry): String? {
        val out = File(entry.cachePath)
        // Defense-in-depth against a hostile DocumentsProvider whose display names
        // slip a traversal past safe() (see [safe] + [contains]): resolve `.`/`..`
        // at the OS level and refuse to write anything that lands outside the
        // mirror root. Without this, an escaped copy could be materialized into
        // (or overwrite) an app-private file and would then dodge cleanup, breaking
        // the "scanned copies are deleted immediately" invariant. (CWE-22.)
        if (!contains(mirrorRoot, out)) return null
        out.parentFile?.mkdirs()
        return runCatching {
            context.contentResolver.openInputStream(entry.uri)?.use { input ->
                out.outputStream().use { input.copyTo(it) }
            } ?: return null
            entry.cachePath
        }.getOrNull()
    }

    /** Delete a single mirrored file (guarded to the mirror). Returns true on success. */
    fun deleteMirror(path: String): Boolean {
        val f = File(path)
        if (!contains(mirrorRoot, f)) return false
        return f.delete()
    }

    /**
     * Wipe the entire scratch mirror. Called at session end (and on launch) so no
     * scanned plaintext outlives the scan — the security property this class
     * exists to uphold. Safe to call repeatedly.
     */
    fun clearMirror() {
        mirrorRoot.deleteRecursively()
    }

    private suspend fun collect(
        dir: DocumentFile,
        dest: File,
        recursive: Boolean,
        includeHidden: Boolean,
        out: MutableList<Entry>,
        used: MutableSet<String>,
        depth: Int = 0,
        folders: List<String> = emptyList(),
    ) {
        // Guard against pathologically (or maliciously) deep SAF trees before they
        // overflow the stack (CWE-674). Files at or above the cap are simply not
        // enumerated; everything shallower is scanned normally.
        if (depth >= MAX_TREE_DEPTH) return
        // Sort children deterministically before assigning cache paths. SAF's
        // DocumentFile.listFiles() gives NO stable ordering across calls, and
        // uniquePath() disambiguates duplicate basenames positionally ("report (1)").
        // Without a stable order, a rescan could hand the same real file a different
        // cache path — which would change its FindingSignature.filePath and make the
        // Insights dedup treat unchanged findings as "new". Ordering by (name, uri)
        // is reproducible for the same tree contents. (uri as the tiebreaker keeps
        // genuinely same-named siblings in a fixed order.)
        val children = dir.listFiles().sortedWith(
            compareBy<DocumentFile>({ it.name ?: "" }, { it.uri.toString() })
        )
        for (child in children) {
            // The cooperative cancellation point. A plain recursion has no suspension
            // point at all, so a cancelled job kept running to completion — this is what
            // makes Cancel actually cancel. Per CHILD rather than per directory: a single
            // directory holding a very large number of files is the common shape, and a
            // per-directory check would not interrupt inside it.
            currentCoroutineContext().ensureActive()
            val name = child.name ?: continue
            val hidden = name.length > 1 && name.startsWith(".")
            if (hidden && !includeHidden) continue

            if (child.isDirectory) {
                if (!recursive) continue
                collect(child, File(dest, safe(name)), recursive, includeHidden, out, used, depth + 1,
                    folders + name)
            } else if (child.isFile) {
                val cachePath = uniquePath(dest, safe(name), used)
                out += Entry(cachePath = cachePath, displayName = name, uri = child.uri, folders = folders)
            }
        }
    }

    /**
     * Reserve a unique cache path for [name] under [dir]. Uses [used] rather than
     * File.exists() because enumeration assigns paths before any bytes are copied.
     */
    private fun uniquePath(dir: File, name: String, used: MutableSet<String>): String {
        val first = File(dir, name)
        if (used.add(first.absolutePath)) return first.absolutePath
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (true) {
            val candidate = File(dir, "$base ($i)$ext")
            if (used.add(candidate.absolutePath)) return candidate.absolutePath
            i++
        }
    }
}
