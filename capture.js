// Run locally by Aside on the hotkey. Prints only a recognised post URL.
const tab = await attachActiveBrowserTab()
const supported = /^https:\/\/(?:(?:www|mobile|old|new|m)\.)?(?:instagram\.com|x\.com|twitter\.com|reddit\.com|youtube\.com|vimeo\.com)\//
if (supported.test(tab.url())) {
    const result = await tab.evaluate(() => {
        const host = location.hostname.replace(/^(www|mobile|old|new|m)\./, "").replace(/^(?:[a-z]{2}\.)?pinterest\.[a-z.]{2,6}$/, "pinterest")
        const pattern = {
            "instagram.com": /^\/(?:[\w.]+\/)?(?:p|reels?|tv)\/[\w-]+\/?$/,
            "x.com": /^\/(?:\w+|i\/web)\/status\/\d+(?:\/(?:photo|video)\/\d+)?\/?$/,
            "twitter.com": /^\/(?:\w+|i\/web)\/status\/\d+(?:\/(?:photo|video)\/\d+)?\/?$/,
            "youtube.com": /^\/(?:watch|shorts\/|live\/)/,
            "vimeo.com": /^\/./,
            "pinterest": /^\/pin\/\d+\/?$/,
            "behance.net": /^\/gallery\/\d+(?:\/[^/]*)?\/?$/,
            "reddit.com": /^\/(?:(?:r\/\w+\/)?comments|gallery)\/[a-z0-9]+(?:\/[^/]+)?\/?$/
        }[host]
        if (!pattern) return ""
        function post(href) {
            if (!href) return ""
            const u = new URL(href, location.href)
            return u.origin === location.origin && pattern.test(u.pathname) ? u.origin + u.pathname : ""
        }
        const pointed = Array.from(document.querySelectorAll(":hover")).pop()
        if (host === "pinterest" || host === "behance.net") {
            const link = pointed?.closest("a[href]")?.href
            const cardSelector = host === "pinterest"
                ? "[data-test-id='pin'], [data-test-id='pinWrapper'], [role='listitem']"
                : "[class*='ProjectCover'], [class*='project-cover'], [class*='Project-']"
            const card = pointed?.closest(cardSelector)
            const anchor = host === "pinterest" ? "a[href*='/pin/']" : "a[href*='/gallery/']"
            return post(link) || post(card?.querySelector(anchor)?.href) || post(location.href)
        }
        if (host === "vimeo.com") {
            const video = href => {
                if (!href) return ""
                const u = new URL(href, location.href)
                if (u.origin !== location.origin) return ""
                const m = u.pathname.match(/^\/(?:channels\/[\w-]+\/|groups\/[\w-]+\/videos\/|album\/\d+\/video\/|ondemand\/[\w-]+\/)?(\d{6,})(\/[0-9a-f]{8,})?\/?$/)
                return m ? u.origin + "/" + m[1] + (m[2] || "") : ""
            }
            const card = pointed?.closest("article, li, [data-clip-id], [class*='clip'], [class*='video_card']")
            return video(pointed?.closest("a[href]")?.href) ||
                   video(card?.querySelector("a[href]")?.href) ||
                   video(location.href)
        }
        if (host === "youtube.com") {
            const video = href => {
                if (!href) return ""
                const u = new URL(href, location.href)
                if (u.origin !== location.origin) return ""
                const v = u.pathname === "/watch" ? u.searchParams.get("v") : (u.pathname.match(/^\/(?:shorts|live)\/([\w-]{11})/) || [])[1]
                return v && /^[\w-]{11}$/.test(v) ? u.origin + "/watch?v=" + v : ""
            }
            const card = pointed?.closest("ytd-rich-item-renderer, ytd-video-renderer, ytd-compact-video-renderer, ytd-grid-video-renderer, ytd-playlist-video-renderer, ytd-reel-item-renderer, ytm-shorts-lockup-view-model, yt-lockup-view-model, ytm-media-item")
            return video(pointed?.closest("a[href]")?.href) ||
                   video(card?.querySelector("a[href*='/watch'], a[href*='/shorts/']")?.href) ||
                   video(location.href)
        }
        const current = post(location.href)
        if (!pointed) return current
        if (host === "instagram.com") {
            if (current) return current
            const direct = post(pointed.closest("a[href]")?.href)
            if (direct) return direct
            const article = pointed.closest("article")
            if (!article) return ""
            const posts = new Set(Array.from(article.querySelectorAll("a[href]"), a => post(a.href)).filter(Boolean))
            return posts.size === 1 ? [...posts][0] : ""
        }
        if (host === "reddit.com") {
            if (current) return current
            const card = pointed.closest("shreddit-post, [data-testid='post-container']")
            return post(card?.getAttribute("permalink")) ||
                   post(card?.querySelector("a[href*='/comments/']")?.href) ||
                   post(pointed.closest("a[href]")?.href)
        }
        const tweet = pointed.closest("article[data-testid='tweet']")
        if (!tweet) return current
        const timestamp = tweet.querySelector("a[href*='/status/'] time")
        return post(timestamp?.closest("a")?.href) ||
               post(tweet.querySelector("a[href*='/status/'][href*='/video/'], a[href*='/status/'][href*='/photo/']")?.href)
    })
    if (result && supported.test(result)) console.log("STIL:" + result)
}
