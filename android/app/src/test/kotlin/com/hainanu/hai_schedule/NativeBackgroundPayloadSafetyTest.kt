package com.hainanu.hai_schedule

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NativeBackgroundPayloadSafetyTest {
    @Test
    fun missingAndEmptyRowsAreNotWritable() {
        assertNull(ScheduleNativeParser.parseValidBackgroundCourses(JSONObject("""{"code":0,"datas":{"schedule":{}}}""")))
        assertNull(ScheduleNativeParser.parseValidBackgroundCourses(JSONObject("""{"code":0,"datas":{"schedule":{"rows":[]}}}""")))
    }

    @Test
    fun missingAndInvalidCreditsStayFiniteAndSerializable() {
        val payload = JSONObject("""{"code":"0","datas":{"schedule":{"rows":[{"WID":"1","KCMC":"Course"},{"WID":"2","KCMC":"Course","XF":"NaN"}]}}}""")
        val courses = requireNotNull(ScheduleNativeParser.parseValidBackgroundCourses(payload))
        assertEquals(2, courses.size)
        courses.forEach { assertEquals(0.0, it.toJson().getDouble("credits"), 0.0) }
    }
}
