// Builds the browser extension and runs its page script on small fake pages.
import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, readFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { JSDOM } from "jsdom"

const root = new URL("..", import.meta.url).pathname
const out = join(mkdtempSync(join(tmpdir(), "grabbit-ext-")), "extension")
execFileSync("python3", ["-I", root + "scripts/build-extension.py", out])
const core = readFileSync(join(out, "generated/core.js"), "utf8")
const sites = readFileSync(join(out, "generated/sites.js"), "utf8")

function pick(url, html) {
    const dom = new JSDOM(html, { url, runScripts: "outside-only" })
    dom.window.eval(core + "\n" + sites + "\nwindow.__result = grabbitPick(GRABBIT_SITES)")
    return dom.window.__result
}

test("the page script finds the open post", () => {
    assert.equal(pick("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5", "<body></body>"),
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    assert.equal(pick("https://no.pinterest.com/pin/190066046753121545/", "<body></body>"),
        "https://www.pinterest.com/pin/190066046753121545/")
})

test("the page script returns nothing on pages it doesn't know", () => {
    assert.equal(pick("https://example.com/", "<body></body>"), "")
})

test("the background and popup scripts parse", () => {
    for (const file of ["background.js", "popup.js"]) {
        execFileSync("node", ["--check", join(out, file)])
    }
    const manifest = JSON.parse(readFileSync(join(out, "manifest.json"), "utf8"))
    assert.equal(manifest.background.service_worker, "background.js")
})
