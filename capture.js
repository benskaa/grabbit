// Run locally by Aside when the hotkey is pressed.
// Prints GRABBIT:<link> for the post under the pointer, or nothing if there is none.
//
// The sites come from the sites/*.json files. Grabbit puts them in place of /*SITES*/[] before
// the script runs. See docs/adding-a-site.md.
const tab = await attachActiveBrowserTab()
const link = await tab.evaluate(() => {
    const SITES = /*SITES*/[]

    // <core>
    // tests/capture.test.mjs runs everything between the core markers.
    function resolve(SITES, location, document, pointed) {
        const PREFIX = /^(?:www|mobile|old|new|m)\./
        const full = (pattern, text) => new RegExp("^(?:" + pattern + ")$").test(text)
        const expand = (template, m) => template.replace(/\$(\d)/g, (_, n) => (m[+n] || ""))

        // Same rules as save.py: returns the canonical link, or "" if the site doesn't recognise it.
        function normalize(site, href) {
            if (!href) return ""
            let u
            try { u = new URL(href, location.href) } catch (e) { return "" }
            if (u.protocol !== "https:") return ""
            const host = u.hostname.toLowerCase().replace(PREFIX, "")
            for (const rule of site.rules) {
                if (!full(rule.host, host)) continue
                const m = new RegExp("^(?:" + rule.url + ")$").exec(u.pathname + (rule.query ? u.search : ""))
                if (m) return expand(rule.canonical, m)
            }
            return ""
        }

        const pageHost = location.hostname.toLowerCase().replace(PREFIX, "")
        const site = SITES.find(s => s.rules.some(r => full(r.host, pageHost)))
        if (!site) return ""
        const capture = site.capture || {}
        const current = normalize(site, location.href)
        if (capture.preferCurrent && current) return current
        if (!pointed) return current

        // 1. A link right under the pointer.
        const direct = normalize(site, pointed.closest("a[href]")?.href)
        if (direct) return direct

        // 2. The card (post container) under the pointer.
        const card = (capture.cards || []).map(selector => pointed.closest(selector)).find(Boolean)
        if (card) {
            if (capture.cardAttribute) {
                const fromAttribute = normalize(site, card.getAttribute(capture.cardAttribute))
                if (fromAttribute) return fromAttribute
            }
            const found = new Set()
            for (const entry of capture.links || []) {
                const selector = typeof entry === "string" ? entry : entry.sel
                for (const element of card.querySelectorAll(selector)) {
                    const target = typeof entry === "string" || !entry.up ? element : element.closest(entry.up)
                    const found1 = normalize(site, target?.href || target?.getAttribute("href"))
                    if (found1) found.add(found1)
                }
                if (found.size && !capture.singleLinkInCard) return [...found][0]
            }
            if (found.size === 1) return [...found][0]
            if (found.size > 1) return ""  // Several posts in one card. Don't guess.
        }

        // 3. The page itself.
        return current
    }
    // </core>

    const hovered = Array.from(document.querySelectorAll(":hover")).pop()
    return resolve(SITES, location, document, hovered)
})
if (typeof link === "string" && /^https:\/\//.test(link)) console.log("GRABBIT:" + link)
