// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Two defects that share a root cause: a key or a predicate that was *almost* right.
 *
 *  - the AI-verdict overlay was keyed by [Finding.id], which is file-LOCAL, so one
 *    file's verdict applied to another file's identically-shaped finding;
 *  - [DocumentOrganizer]'s `bucket()` called a file "Clean" on zero findings alone,
 *    without asking whether the engine had actually read it.
 */
class VerdictKeyAndCleanBucketTest {

    private fun finding(
        band: Confidence,
        masked: String = "449-**-****",
        ordinal: Int = 0,
    ) = Finding(
        type = "SSN",
        validator = "ssn",
        confidence = band,
        confidenceScore = 90,
        line = 1,
        masked = masked,
        matchText = "449-87-4100",
        rationale = "",
        verdict = "",
        ordinal = ordinal,
    )

    private fun file(path: String, f: Finding, incomplete: Boolean = false, error: String = "") =
        FileFindings(
            path = path,
            name = path.substringAfterLast('/'),
            findingCount = 1,
            high = if (f.confidence == Confidence.HIGH) 1 else 0,
            medium = if (f.confidence == Confidence.MEDIUM) 1 else 0,
            low = if (f.confidence == Confidence.LOW) 1 else 0,
            incomplete = incomplete,
            error = error,
            findings = listOf(f),
        )

    // --- the key ----------------------------------------------------------------

    @Test
    fun twoFilesProduceCollidingUnqualifiedIdsButDistinctQualifiedOnes() {
        // Not contrived: same validator, type, line and masked SHAPE is ordinary for a
        // masked SSN on line 1 of two documents. Note the BANDS differ — `confidence`
        // is not part of the id, which is what let a verdict cross over and change one.
        val a = finding(Confidence.LOW)
        val b = finding(Confidence.HIGH)
        assertEquals("the unqualified ids collide — this is the defect's premise", a.id, b.id)
        assertNotEquals(
            "qualifying by path must separate them",
            a.qualifiedId("/tmp/a.txt"),
            b.qualifiedId("/tmp/b.txt"),
        )
    }

    @Test
    fun aVerdictDoesNotLeakOntoAnIdenticallyShapedFindingInAnotherFile() {
        val lowFile = file("/tmp/a.txt", finding(Confidence.LOW))
        val highFile = file("/tmp/b.txt", finding(Confidence.HIGH))
        // A verdict earned by the LOW finding in a.txt.
        val verdict = AIVerdict(
            assessment = AIAssessment.REAL,
            reason = "looks real",
            engineConfidence = Confidence.LOW,
            suggestedConfidence = Confidence.LOW,
        )
        val state = ScanUiState(
            findingsByPath = mapOf(lowFile.path to lowFile, highFile.path to highFile),
            aiVerdicts = mapOf(lowFile.findings.single().qualifiedId(lowFile.path) to verdict),
        )

        // b.txt's HIGH finding must be untouched — before the fix its band was read
        // through the colliding key and displayed (and persisted) as LOW.
        assertEquals(
            Confidence.HIGH,
            state.effectiveConfidence(highFile.path, highFile.findings.single()),
        )
        assertEquals(
            Confidence.LOW,
            state.effectiveConfidence(lowFile.path, lowFile.findings.single()),
        )
    }

    @Test
    fun applyingAVerdictCanNeverLowerABandEvenIfItReachesTheWrongFinding() {
        // Defence in depth, and the reason the clamp is at APPLICATION time. AIVerdict
        // .adjusted is raise-only relative to the band it was CONSTRUCTED with, which is
        // a weaker guarantee than the KDoc's "can only ever raise, never lower": a
        // verdict built for a LOW finding carries suggestedConfidence = LOW. Force the
        // bad case by keying it deliberately at the HIGH finding.
        val high = finding(Confidence.HIGH)
        val f = file("/tmp/b.txt", high)
        val lowering = AIVerdict(
            assessment = AIAssessment.REAL,
            reason = "",
            engineConfidence = Confidence.LOW,
            suggestedConfidence = Confidence.LOW,
        )
        val state = ScanUiState(
            findingsByPath = mapOf(f.path to f),
            aiVerdicts = mapOf(high.qualifiedId(f.path) to lowering),
        )
        assertEquals(
            "a verdict must never lower a band, however it got there",
            Confidence.HIGH,
            state.effectiveConfidence(f.path, high),
        )
    }

    @Test
    fun aRaisingVerdictStillRaises() {
        // The clamp must not break the feature it guards.
        val low = finding(Confidence.LOW)
        val f = file("/tmp/a.txt", low)
        val raising = AIVerdict(
            assessment = AIAssessment.HIGH_RISK,
            reason = "",
            engineConfidence = Confidence.LOW,
            suggestedConfidence = Confidence.HIGH,
        )
        val state = ScanUiState(
            findingsByPath = mapOf(f.path to f),
            aiVerdicts = mapOf(low.qualifiedId(f.path) to raising),
        )
        assertEquals(Confidence.HIGH, state.effectiveConfidence(f.path, low))
    }

    // --- the predicate ----------------------------------------------------------

    private fun doc(path: String) = FoundDocument(
        path = path,
        name = path.substringAfterLast('/'),
        ext = "txt",
        size = 10,
        sizeHuman = "10 B",
    )

    private fun bucketOf(f: FileFindings): String {
        val sections = DocumentOrganizer.organize(
            documents = listOf(doc(f.path)),
            findings = mapOf(f.path to f),
            group = DocGroupMode.FINDINGS,
            sort = DocSortMode.NAME,
            search = "",
        )
        return sections.single().title.substringBefore(" ·")
    }

    @Test
    fun anIncompleteFileIsNotFiledAsClean() {
        val zeroFindings = FileFindings(
            path = "/tmp/payroll.docx", name = "payroll.docx",
            findingCount = 0, high = 0, medium = 0, low = 0,
            incomplete = true, error = "", findings = emptyList(),
        )
        assertEquals("Not fully scanned", bucketOf(zeroFindings))
    }

    @Test
    fun anErroredFileIsNotFiledAsClean() {
        val errored = FileFindings(
            path = "/tmp/broken.pdf", name = "broken.pdf",
            findingCount = 0, high = 0, medium = 0, low = 0,
            incomplete = false, error = "could not read", findings = emptyList(),
        )
        assertEquals("Not fully scanned", bucketOf(errored))
    }

    @Test
    fun aGenuinelyCleanFileIsStillClean() {
        // The control: the new conditions must not swallow a real clean result.
        val clean = FileFindings(
            path = "/tmp/notes.txt", name = "notes.txt",
            findingCount = 0, high = 0, medium = 0, low = 0,
            incomplete = false, error = "", findings = emptyList(),
        )
        assertEquals("Clean", bucketOf(clean))
    }

    @Test
    fun findingsStillOutrankTheIncompleteCaveat() {
        // A file with findings AND incomplete is "Needs review": the findings are the
        // actionable fact, and the detail screen carries the partial-scan caveat.
        val both = file("/tmp/a.txt", finding(Confidence.HIGH), incomplete = true)
        assertEquals("Needs review", bucketOf(both))
    }

    @Test
    fun theNewBucketIsInTheOrderListSoItsDocumentsAreNotDropped() {
        // The bucket list drives inclusion as well as order — sections are built by
        // mapping over it — so a bucket missing from it silently loses its documents.
        val incomplete = FileFindings(
            path = "/tmp/a.docx", name = "a.docx",
            findingCount = 0, high = 0, medium = 0, low = 0,
            incomplete = true, error = "", findings = emptyList(),
        )
        val sections = DocumentOrganizer.organize(
            documents = listOf(doc(incomplete.path)),
            findings = mapOf(incomplete.path to incomplete),
            group = DocGroupMode.FINDINGS,
            sort = DocSortMode.NAME,
            search = "",
        )
        assertEquals("the document must still appear", 1, sections.sumOf { it.documents.size })
        assertTrue(sections.single().title.startsWith("Not fully scanned"))
    }
}
