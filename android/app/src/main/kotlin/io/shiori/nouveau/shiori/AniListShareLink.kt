package io.shiori.nouveau.shiori

import java.net.URI
import java.net.URISyntaxException

/** Only forward a single content URL. Flutter validates the destination and its IDs. */
internal object AniListShareLink {
    private val urls =
        Regex(
            """(?:(?:https?|shiori)://|(?<![\w./@:-])(?:www\.)?anilist\.co/)[^\s<>"'“”‘’《》【】（）「」，。]+""",
            RegexOption.IGNORE_CASE,
        )
    private val credentials =
        Regex(
            """(?:access_token|refresh_token|id_token|token_type|oauth_token|client_secret)\s*=|[?#&](?:token|code|auth_token)=""",
            RegexOption.IGNORE_CASE,
        )
    private val escapedAscii = Regex("""%(?:25)?([0-7][0-9a-fA-F])""")
    private val routes =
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
        val decoded = escapedAscii.replace(text) { it.groupValues[1].toInt(16).toChar().toString() }
        if (credentials.containsMatchIn(decoded)) return null
        val match = urls.findAll(text).singleOrNull() ?: return null
        val url = match.value.trimEnd('.', ',', ')', ']', '}', ';', '；')
        if ('\\' in url || url.indexOf("://") != url.lastIndexOf("://")) return null
        val address = if ("://" in url) url else "https://$url"
        if (address.length > 2048) return null
        val uri =
            try {
                URI(address)
            } catch (_: URISyntaxException) {
                return null
            }
        val scheme = uri.scheme?.lowercase()
        val authority = uri.rawAuthority?.lowercase()
        val website =
            (scheme == "https" || scheme == "http") &&
                (authority == "anilist.co" || authority == "www.anilist.co")
        if (!website && !(scheme == "shiori" && authority == "anilist")) return null
        val page = uri.rawPath?.removePrefix("/")?.substringBefore("/")?.lowercase()
        return address.takeIf { page in routes }
    }
}
