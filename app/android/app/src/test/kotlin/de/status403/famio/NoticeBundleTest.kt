package de.status403.famio

import de.status403.famio.NoticeBundle.Summary
import org.junit.Assert.assertEquals
import org.junit.Test

/** When Famio's notifications have a summary (#667): see [NoticeBundle]. */
class NoticeBundleTest {
    private fun after(shown: Set<Int>, posted: Set<Int> = emptySet(), removed: Set<Int> = emptySet()) =
        NoticeBundle.summary(shown, posted, removed)

    @Test
    fun oneAloneNeedsNoSummary() {
        assertEquals(Summary.KEEP, after(emptySet(), posted = setOf(5)))
        // Shown again (changed), it is still one.
        assertEquals(Summary.KEEP, after(setOf(5), posted = setOf(5)))
    }

    @Test
    fun fromTheSecondOnTheyAreABundle() {
        assertEquals(Summary.SHOW, after(setOf(5), posted = setOf(6)))
        // Two at once, before the system lists either.
        assertEquals(Summary.SHOW, after(emptySet(), posted = setOf(5, 6)))
    }

    @Test
    fun theSummaryGoesOnlyWithTheLastOne() {
        // Taken away earlier it would take the others along.
        assertEquals(Summary.KEEP, after(setOf(5, 6, 7), removed = setOf(5)))
        assertEquals(Summary.KEEP, after(setOf(5, 6), removed = setOf(5)))
        assertEquals(Summary.REMOVE, after(setOf(5), removed = setOf(5)))
        assertEquals(Summary.REMOVE, after(emptySet(), removed = setOf(5)))
    }
}
