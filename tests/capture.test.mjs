// Runs the pointer logic of capture.js on small fake pages, with the real sites/*.json.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync, readdirSync } from "node:fs"
import { JSDOM } from "jsdom"

const root = new URL("..", import.meta.url).pathname
const script = readFileSync(root + "capture.js", "utf8")
const core = script.split("// <core>")[1].split("// </core>")[0]
const resolve = new Function(core + "; return resolve")()
const sites = readdirSync(root + "sites").filter(f => f.endsWith(".json"))
    .map(f => JSON.parse(readFileSync(root + "sites/" + f, "utf8")))

function run(url, html, pointedSelector) {
    const dom = new JSDOM(html, { url })
    const { document, location } = dom.window
    const pointed = pointedSelector ? document.querySelector(pointedSelector) : null
    return resolve(sites, location, document, pointed)
}

test("capture.js has the placeholder Grabbit fills in", () => {
    assert.ok(script.includes("/*SITES*/[]"))
})

test("urls.json agrees with the JavaScript rules", () => {
    const cases = JSON.parse(readFileSync(root + "tests/urls.json", "utf8"))
    for (const c of cases) {
        // Opening the page itself, with nothing under the pointer.
        const got = run(c.url, "<body></body>", null)
        assert.equal(got, c.key === null ? "" : c.canonical, c.url)
    }
})

test("Instagram: the open post wins, a feed picks the post under the pointer", () => {
    assert.equal(run("https://www.instagram.com/p/AAA111/", "<a href='/p/BBB222/'><img id=x></a>", "#x"),
        "https://www.instagram.com/p/AAA111/")
    const feed = "<article><a href='/p/BBB222/'><div id=x></div></a></article>"
    assert.equal(run("https://www.instagram.com/", feed, "#x"), "https://www.instagram.com/p/BBB222/")
    const two = "<article><div id=x></div><a href='/p/AAA111/'>a</a><a href='/p/BBB222/'>b</a></article>"
    assert.equal(run("https://www.instagram.com/", two, "#x"), "")
})

test("X: the timestamp of the tweet under the pointer", () => {
    const html = `<article data-testid="tweet"><div id=x>text</div>
        <a href="/user/status/111"><time>1h</time></a></article>
        <article data-testid="tweet"><div id=y>text</div><a href="/other/status/222"><time>2h</time></a></article>`
    assert.equal(run("https://x.com/home", html, "#x"), "https://x.com/user/status/111")
    assert.equal(run("https://x.com/home", html, "#y"), "https://x.com/other/status/222")
})

test("Reddit: the open post wins, a card gives its permalink", () => {
    assert.equal(run("https://www.reddit.com/r/a/comments/abc123/t/", "<div id=x></div>", "#x"),
        "https://www.reddit.com/comments/abc123/")
    const feed = "<shreddit-post permalink='/r/a/comments/zzz999/title/'><div id=x></div></shreddit-post>"
    assert.equal(run("https://www.reddit.com/r/a/", feed, "#x"), "https://www.reddit.com/comments/zzz999/")
})

test("YouTube: a video card in a list", () => {
    const html = "<ytd-rich-item-renderer><div id=x></div><a href='/watch?v=dQw4w9WgXcQ&pp=x'>t</a></ytd-rich-item-renderer>"
    assert.equal(run("https://www.youtube.com/", html, "#x"), "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    assert.equal(run("https://www.youtube.com/watch?v=aaaaaaaaaaa", "<div id=x></div>", "#x"),
        "https://www.youtube.com/watch?v=aaaaaaaaaaa")
})

test("Pinterest and Behance: a link or a card", () => {
    const pin = "<div data-test-id='pin'><div id=x></div><a href='/pin/12345/'>p</a></div>"
    assert.equal(run("https://www.pinterest.com/", pin, "#x"), "https://www.pinterest.com/pin/12345/")
    const work = "<div class='ProjectCover-root'><div id=x></div><a href='/gallery/999/Title'>p</a></div>"
    assert.equal(run("https://www.behance.net/", work, "#x"), "https://www.behance.net/gallery/999")
})

test("Vimeo: a clip in a list", () => {
    const html = "<li><div id=x></div><a href='/76979871'>t</a></li>"
    assert.equal(run("https://vimeo.com/watch", html, "#x"), "https://vimeo.com/76979871")
})

test("Links to other sites are ignored", () => {
    const html = "<shreddit-post permalink='/r/a/comments/zzz999/t/'><a id=x href='https://www.youtube.com/watch?v=dQw4w9WgXcQ'>yt</a></shreddit-post>"
    assert.equal(run("https://www.reddit.com/r/a/", html, "#x"), "https://www.reddit.com/comments/zzz999/")
})

test("Pages Grabbit doesn't know give nothing", () => {
    assert.equal(run("https://example.com/p/ABC123/", "<div id=x></div>", "#x"), "")
})
