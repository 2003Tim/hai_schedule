package com.hainanu.hai_schedule

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ClassSilenceSchedulerTest {
    @Test
    fun deniedPolicyDiscardsExpiredOrDisabledSnapshot() {
        assertTrue(ClassSilenceScheduler.shouldDiscardSnapshotAfterPolicyLoss(100, 100, true))
        assertTrue(ClassSilenceScheduler.shouldDiscardSnapshotAfterPolicyLoss(200, 100, false))
        assertFalse(ClassSilenceScheduler.shouldDiscardSnapshotAfterPolicyLoss(200, 100, true))
    }
}
