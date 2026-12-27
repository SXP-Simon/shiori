package io.shiori.nouveau.shiori

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.URI

class BangumiShareLinkTest {
    @Test
    fun routesEachPublicPageWithoutDroppingTheServiceOnWarmStart() {
        val paths =
            listOf(
                "subject/2345",
                "subject/topic/21",
                "group/topic/21",
                "group/dev",
                "group/test_a-1",
                "index/15",
                "person/18",
                "character/17",
                "ep/27",
                "blog/1",
                "user/a_bC123",
            )
        for (domain in listOf("bgm.tv", "bangumi.tv", "chii.in")) {
            for (path in paths) {
                val target = "shiori://bangumi/$path"
                for (scheme in listOf("http", "https")) {
                    val url = "$scheme://$domain/$path"
                    assertEquals(target, ContentShareLink.bangumiRoute(url))
                    assertEquals(target, ContentShareLink.extract("分享页面（$url/）。"))
                }
                assertEquals(target, ContentShareLink.extract("See $domain/$path"))
                assertEquals(target, ContentShareLink.bangumiRoute("shiori://bangumi/bangumi/$path"))
                assertEquals(target, ContentShareLink.bangumiRoute(target))
                assertEquals("bangumi", URI(target).authority)
                assertEquals("/$path", URI(target).path)
            }
        }
        assertEquals(
            "shiori://bangumi/subject/3",
            ContentShareLink.bangumiRoute("HTTPS://BGM.TV/subject/3"),
        )
    }

    @Test
    fun keepsAniListAndOAuthCallbacksOnTheExistingPath() {
        assertFalse(ContentShareLink.isBangumiOrigin("shiori", "anilist"))
        assertFalse(ContentShareLink.isBangumiOrigin("https", "anilist.co"))
        assertFalse(ContentShareLink.isBangumiOrigin("https", "next.bgm.tv"))
        assertFalse(ContentShareLink.isBangumiOrigin("https", "bangumi"))
        assertFalse(ContentShareLink.isBangumiOrigin("shiori", "bgm.tv"))
        assertTrue(ContentShareLink.isBangumiOrigin("shiori", "BANGUMI"))
        assertTrue(ContentShareLink.isBangumiOrigin("HTTP", "BGM.TV"))
        assertNull(ContentShareLink.bangumiRoute("shiori://anilist/#access_token=fixture"))
        val character = "https://anilist.co/character/17"
        assertEquals(character, ContentShareLink.extract(character))
    }

    @Test
    fun rejectsNonContentUrlsAndNonCanonicalIdentities() {
        for (
        url in
        listOf(
            "https://www.bgm.tv/subject/1",
            "https://bgm.tv.evil.example/subject/1",
            "https://alice@bgm.tv/subject/1",
            "https://bgm.tv:8080/subject/1",
            "https://bgm.tv/subject/0",
            "https://bgm.tv/ep/01",
            "https://bgm.tv/index/-1",
            "https://bgm.tv/character/1234567890",
            "https://bgm.tv/user/a-b",
            "https://bgm.tv/user/" + "a".repeat(65),
            "https://bgm.tv/person/abc",
            "https://bgm.tv/subject/topic/x",
            "https://bgm.tv/group/topic",
            "https://bgm.tv/group/topic/0",
            "https://bgm.tv/group/-/topics",
            "https://bgm.tv/group/a?token=redacted",
            "https://bgm.tv/subject/1/ep",
            "https://bgm.tv/subject/1/episode/2?number=3",
            "shiori://bangumi/subject/1/episode/2?number=3",
            "shiori://bangumi/bangumi/bangumi/ep/1",
            "https://bgm.tv/bangumi/ep/1",
            "https://bgm.tv/user/../ep/1",
            "https://bgm.tv/user/%2e%2e/ep/1",
            "https://bgm.tv/ep/2%2F3",
            "https://bgm.tv/ep/9?",
            "https://bgm.tv/ep/9#comment",
            "https://bgm.tv/subject/1?access_token=fixture",
            "https://bgm.tv/subject/1?x=https://bgm.tv/subject/2",
            "https://bgm.tv/oauth/authorize",
            "shiori://bangumi/callback?code=fixture",
        )
        ) {
            assertNull(url, ContentShareLink.bangumiRoute(url))
            assertNull(url, ContentShareLink.extract(url))
        }
    }

    @Test
    fun neverForwardsAmbiguousOrSensitiveShares() {
        val show = "https://bgm.tv/subject/1"
        for (
        shared in
        listOf(
            "$show https://anilist.co/anime/20",
            "$show anilist.co/anime/20",
            "https://anilist.co/anime/1 chii.in/subject/1",
            "$show bgm.tv/ep/2",
            "$show\nBearer fixture",
            "code=fixture $show",
            "token=fixture $show",
            "secret=fixture $show",
            "%2561ccess_token%253Dfixture $show",
            "https://other.example/?target=$show",
        )
        ) {
            assertNull(shared, ContentShareLink.extract(shared))
        }
    }
}
