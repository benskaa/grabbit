// Builds the browser extension and runs its page script on small fake pages.
import { after, test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import vm from "node:vm"
import { JSDOM } from "jsdom"

const root = new URL("..", import.meta.url).pathname
const temp = mkdtempSync(join(tmpdir(), "grabbit-ext-"))
after(() => rmSync(temp, { recursive: true, force: true }))
const out = join(temp, "extension")
execFileSync("python3", ["-I", root + "scripts/build-extension.py", out])
const firefox = join(temp, "extension-firefox")
execFileSync("python3", ["-I", root + "scripts/build-extension.py", "--firefox", firefox])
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

test("the Firefox build's scripts parse", () => {
    for (const file of ["background.js", "popup.js", "generated/core.js", "generated/sites.js"]) {
        execFileSync("node", ["--check", join(firefox, file)])
    }
    const manifest = JSON.parse(readFileSync(join(firefox, "manifest.json"), "utf8"))
    assert.deepEqual(manifest.background.scripts, ["generated/core.js", "generated/sites.js", "background.js"])
    assert.equal(manifest.background.service_worker, undefined)
    assert.equal(manifest.browser_specific_settings.gecko.id, "grabbit@wiltrus.no")
})

// A fake browser, just enough for background.js to start and say hello to grabbit-host.
function fakeBrowser() {
    const listener = () => ({ addListener() {} })
    const sent = []
    const api = {
        runtime: {
            connectNative: () => ({
                onMessage: listener(), onDisconnect: listener(), postMessage: (m) => sent.push(m),
            }),
            getManifest: () => ({ version: "1" }),
            onStartup: listener(), onInstalled: listener(), onMessage: listener(),
        },
        permissions: { contains: async () => true, onAdded: listener(), onRemoved: listener() },
        action: { setBadgeText: async () => {}, setBadgeBackgroundColor: async () => {} },
    }
    return { api, sent }
}

test("background.js loads the page script only where nothing loaded it yet", () => {
    // Chromium: a service worker that loads the generated scripts itself.
    const chrome = fakeBrowser()
    const imported = []
    vm.runInNewContext(readFileSync(join(out, "background.js"), "utf8"), {
        chrome: chrome.api, setTimeout, importScripts: (...files) => imported.push(...files),
    })
    assert.deepEqual(imported, ["generated/core.js", "generated/sites.js"])
    assert.equal(chrome.sent[0].type, "hello")

    // Firefox: an event page. The manifest loads the generated scripts first. No importScripts.
    const firefoxBrowser = fakeBrowser()
    const context = vm.createContext({ chrome: {}, browser: firefoxBrowser.api, setTimeout })
    for (const file of ["generated/core.js", "generated/sites.js", "background.js"]) {
        vm.runInContext(readFileSync(join(firefox, file), "utf8"), context)
    }
    assert.equal(firefoxBrowser.sent[0].type, "hello")
    assert.equal(typeof vm.runInContext("grabbitPick", context), "function")
})
