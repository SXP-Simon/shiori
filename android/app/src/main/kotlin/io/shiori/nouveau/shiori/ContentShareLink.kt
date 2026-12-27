package io.shiori.nouveau.shiori

import java.net.URI
import java.net.URISyntaxException

/** Send a single validated destination to Flutter. Never forward the surrounding text. */
internal object ContentShareLink {
    private val urls =
        Regex(
            """(?:(?:https?|shiori)://|(?<![\w./@:-])(?:(?:www\.)?anilist\.co|bgm\.tv|bangumi\.tv|chii\.in)/)[^\s<>"'“”‘’《》【】（）「」，。]+""",
            RegexOption.IGNORE_CASE,
        )
    private val credentials =
        Regex(
            """(?:access_token|refresh_token|id_token|token_type|oauth_token|client_secret)\s*=|(?:^|[?&#:\s])(?:token|code|auth_token|secret)\s*=|(?:^|\s)bearer\s+""",
            RegexOption.IGNORE_CASE,
        )
    private val escapedAscii = Regex("""%(?:25)?([0-7][0-9a-fA-F])""")
    private val bangumiSites = setOf("bgm.tv", "bangumi.tv", "chii.in")
    private val bangumiContent =
        Regex(
            """/(?:subject/(?:topic/)?[1-9][0-9]{0,8}|(?:person|character|ep|blog|index)/[1-9][0-9]{0,8}|""" +
                """user/[A-Za-z0-9_]{1,64}|group/(?:topic/[1-9][0-9]{0,8}|(?!topic/?$)[A-Za-z0-9_][A-Za-z0-9_-]{0,63}))/?""",
        )
    private val aniListRoutes =
        setOf(
            "anime",
            "manga",
            "character",
            "staff",
            "studio",
            "user",
            "review",
            "reviews",
            "activity",
            "forum",
            "social",
            "search",
            "recommendations",
            "home",
            "notifications",
        )

    fun extract(shared: CharSequence?): String? {
        if (shared == null || shared.length !in 1..8192) return null
        val text = shared.toString()
        val decoded =
            escapedAscii.replace(text) {
                it.groupValues[1]
                    .toInt(16)
                    .toChar()
                    .toString()
            }
        if (credentials.containsMatchIn(decoded)) return null
        val match = urls.findAll(text).singleOrNull() ?: return null
        val url = match.value.trimEnd('.', ',', ')', ']', '}', ';', '；')
        if ('\\' in url || url.indexOf("://") != url.lastIndexOf("://")) return null
        val address = if ("://" in url) url else "https://$url"
        val uri = parse(address) ?: return null
        if (isBangumiOrigin(uri.scheme, uri.rawAuthority)) return bangumiRoute(uri)

        val scheme = uri.scheme?.lowercase()
        val authority = uri.rawAuthority?.lowercase()
        val website =
            (scheme == "https" || scheme == "http") &&
                (authority == "anilist.co" || authority == "www.anilist.co")
        if (!website && !(scheme == "shiori" && authority == "anilist")) return null
        val page =
            uri.rawPath
                ?.removePrefix("/")
                ?.substringBefore("/")
                ?.lowercase()
        return address.takeIf { page in aniListRoutes }
    }

    fun isBangumiOrigin(
        scheme: String?,
        host: String?,
    ): Boolean =
        when (scheme?.lowercase()) {
            "http", "https" -> host?.lowercase() in bangumiSites
            "shiori" -> host.equals("bangumi", ignoreCase = true)
            else -> false
        }

    fun bangumiRoute(address: String): String? {
        val uri = parse(address) ?: return null
        if (!isBangumiOrigin(uri.scheme, uri.rawAuthority)) return null
        return bangumiRoute(uri)
    }

    private fun bangumiRoute(uri: URI): String? {
        if (uri.rawQuery != null || uri.rawFragment != null) return null
        val raw = uri.rawPath ?: return null
        val path = if (uri.scheme.equals("shiori", ignoreCase = true)) raw.removePrefix("/bangumi") else raw
        if (!bangumiContent.matches(path)) return null
        // Keep the authority for both initialRoute and pushRouteInformation.
        // Flutter uses it to distinguish /character and /user from AniList.
        return "shiori://bangumi" + path.removeSuffix("/")
    }

    private fun parse(address: String): URI? {
        if (address.length > 2048) return null
        return try {
            URI(address)
        } catch (_: URISyntaxException) {
            null
        }
    }
}
