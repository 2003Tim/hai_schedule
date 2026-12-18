package com.hainanu.hai_schedule

import org.junit.Assert.*
import org.junit.Test

class NativePortalPolicyTest {
    @Test
    fun staleAttemptNeverChangesCurrentAlarm() {
        assertEquals(NativeSyncFinalization.IGNORE, nativeSyncFinalization(true, true, false))
        assertEquals(NativeSyncFinalization.IGNORE, nativeSyncFinalization(false, false, true))
        assertEquals(NativeSyncFinalization.DISABLE, nativeSyncFinalization(false, true, false))
        assertEquals(NativeSyncFinalization.RESCHEDULE, nativeSyncFinalization(false, true, true))
    }

    @Test
    fun onlyValidatedHttpsHopsMayCarryPortalTraffic() {
        val start = requireNotNull(NativePortalPolicy.uri("https://ehall.hainanu.edu.cn/start?q=secret"))
        assertNotNull(NativePortalPolicy.redirect(start, "https://authserver.hainanu.edu.cn:443/login"))
        assertNotNull(NativePortalPolicy.redirect(start, "/next"))
        listOf(
            "http://ehall.hainanu.edu.cn/next",
            "https://ehall.hainanu.edu.cn:444/next",
            "https://user@ehall.hainanu.edu.cn/next",
            "https://ehall.hainanu.edu.cn.example.com/next",
        ).forEach { assertNull(NativePortalPolicy.redirect(start, it)) }
        assertNull(NativePortalPolicy.referer(start.toString(),
            requireNotNull(NativePortalPolicy.uri("https://authserver.hainanu.edu.cn/login"))))
    }

    @Test
    fun cookiesStayOnOriginalHostAndPathAndRespectDeletion() {
        val jar = NativePortalCookies()
        val portal = "https://ehall.hainanu.edu.cn"
        jar.store("$portal/app/start", listOf("sid=portal; Path=/app; Domain=.hainanu.edu.cn; Secure"))
        jar.store("https://authserver.hainanu.edu.cn/login", listOf("sid=auth; Path=/"))
        assertEquals("sid=portal", jar.header("$portal/app/data"))
        assertEquals("", jar.header("$portal/apple"))
        assertEquals("sid=auth", jar.header("https://authserver.hainanu.edu.cn/app"))
        jar.store("$portal/app/end", listOf("sid=deleted; Path=/app; Max-Age=0"))
        assertEquals("", jar.header("$portal/app/data"))
    }
}
