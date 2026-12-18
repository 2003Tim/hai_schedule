package com.hainanu.hai_schedule

import java.net.HttpCookie
import java.net.URI
import java.util.Locale

internal object NativePortalPolicy {
    private val hosts = setOf("ehall.hainanu.edu.cn", "authserver.hainanu.edu.cn")

    fun uri(value: String?): URI? = runCatching {
        URI(value.orEmpty()).takeIf {
            it.scheme.equals("https", ignoreCase = true) &&
                (it.port == -1 || it.port == 443) &&
                it.rawUserInfo == null &&
                it.host?.lowercase(Locale.ROOT).orEmpty() in hosts
        }
    }.getOrNull()

    fun redirect(from: URI, location: String): URI? = runCatching {
        uri(from.resolve(location).toString())
    }.getOrNull()

    fun referer(value: String?, target: URI): String? =
        uri(value)?.takeIf { it.host.equals(target.host, ignoreCase = true) }?.let {
            // Strip fragments even when navigation remains within the same host.
            it.toString().substringBefore('#')
        }
}

internal class NativePortalCookies {
    private data class Key(val host: String, val path: String, val name: String)

    private val cookies = linkedMapOf<Key, HttpCookie>()

    fun store(url: String, setCookieHeaders: List<String>) {
        val uri = NativePortalPolicy.uri(url) ?: return
        val host = uri.host.lowercase(Locale.ROOT)
        val requestPath = uri.rawPath.orEmpty()
        val defaultPath = requestPath.substringBeforeLast('/', "").ifEmpty { "/" }
        for (header in setCookieHeaders) {
            for (cookie in runCatching { HttpCookie.parse(header) }.getOrDefault(emptyList())) {
                val domain = cookie.domain?.trimStart('.')?.lowercase(Locale.ROOT)
                if (domain != null && host != domain && !host.endsWith(".$domain")) continue
                val path = cookie.path?.takeIf { it.startsWith('/') } ?: defaultPath
                val key = Key(host, path, cookie.name)
                if (cookie.hasExpired()) cookies.remove(key) else cookies[key] = cookie
            }
        }
    }

    fun header(url: String): String {
        val uri = NativePortalPolicy.uri(url) ?: return ""
        val host = uri.host.lowercase(Locale.ROOT)
        val requestPath = uri.rawPath.orEmpty().ifEmpty { "/" }
        cookies.entries.removeAll { it.value.hasExpired() }
        return cookies.entries.asSequence()
            .filter { (key, _) ->
                key.host == host && (requestPath == key.path ||
                    (requestPath.startsWith(key.path) &&
                        (key.path.endsWith('/') || requestPath.getOrNull(key.path.length) == '/')))
            }
            .sortedByDescending { it.key.path.length }
            .joinToString("; ") { (key, cookie) -> "${key.name}=${cookie.value}" }
    }
}

internal enum class NativeSyncFinalization { IGNORE, RESCHEDULE, DISABLE }

internal fun nativeSyncFinalization(stale: Boolean, isCurrent: Boolean, shouldReschedule: Boolean) = when {
    stale || !isCurrent -> NativeSyncFinalization.IGNORE
    shouldReschedule -> NativeSyncFinalization.RESCHEDULE
    else -> NativeSyncFinalization.DISABLE
}
