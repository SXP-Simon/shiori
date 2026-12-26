package io.shiori.nouveau.shiori

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AniListShareLinkTest {
    @Test
    fun preservesOnlyTheDestination() {
        val activity = "https://anilist.co/activity/1235238605"
        val comment = "https://www.anilist.co/forum/thread/88020/comment/3106987"
        assertEquals(activity, AniListShareLink.extract("Read this\n$activity"))
        assertEquals(comment, AniListShareLink.extract("评论（$comment）。"))
        assertEquals(
            "https://anilist.co/search/anime?genres=Drama",
            AniListShareLink.extract("anilist.co/search/anime?genres=Drama"),
        )
        val person = "shiori://anilist/character/281250"
        assertEquals(person, AniListShareLink.extract(person))
    }

    @Test
    fun ignoresUnrelatedAmbiguousOrSensitiveShares() {
        val title = "https://anilist.co/anime/210031"
        for (text in
            listOf(
                null,
                "Just text",
                "https://other.example/anime/1",
                "https://anilist.co.example/anime/1",
                "https://other.example/?url=$title",
                "https://somebody@anilist.co/anime/1",
                "https://anilist.co:4040/anime/1",
                "$title https://anilist.co/review/123",
                "$title?redirect=https://other.example/",
                "https://anilist.co/api/v2/oauth/authorize",
                "$title#access_token=fixture",
                "$title?%61ccess_token%3Dfixture",
                "$title\naccess_token=fixture",
                "$title/" + "a".repeat(2048),
                "$title\n" + "a".repeat(8192),
            )) {
            assertNull(AniListShareLink.extract(text))
        }
    }
}
