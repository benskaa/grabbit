// Grabbit's browser extension. The Mac app owns the shortcut. When it is pressed in this
// browser, the app asks the extension (through a small native helper, grabbit-host) which post
// is under the pointer, and the extension answers with its link.
//
// generated/core.js and generated/sites.js are made by scripts/build-extension.py from
// capture.js and sites/*.json, so the browser and Aside use exactly the same rules.
importScripts("generated/core.js", "generated/sites.js")

const HOST = "no.wiltrus.grabbit"
let port = null
let retryDelay = 1000
let state = { connected: false, error: "Connecting to Grabbit …" }

function connect() {
    if (port) return
    try {
        port = chrome.runtime.connectNative(HOST)
    } catch (e) {
        state = { connected: false, error: String(e.message || e) }
        return retryLater()
    }
    port.onMessage.addListener(onHostMessage)
    port.onDisconnect.addListener(() => {
        const reason = chrome.runtime.lastError?.message || "Grabbit closed the connection."
        state = { connected: false, error: reason }
        port = null
        retryLater()
    })
    port.postMessage({ type: "hello", version: chrome.runtime.getManifest().version })
}

function retryLater() {
    setTimeout(connect, retryDelay)
    retryDelay = Math.min(retryDelay * 2, 60000)
}

async function onHostMessage(message) {
    if (message.type === "hello") {
        state = { connected: true, error: "", app: message.version }
        retryDelay = 1000
        return
    }
    if (message.type !== "grab") return
    const reply = { type: "result", id: message.id, focused: false, link: "", page: "", error: "" }
    try {
        const win = await chrome.windows.getLastFocused()
        reply.focused = Boolean(win.focused)
        const [tab] = await chrome.tabs.query({ active: true, windowId: win.id })
        if (tab) {
            reply.page = tab.url || ""
            const [frame] = await chrome.scripting.executeScript({
                target: { tabId: tab.id },
                func: grabbitPick,
                args: [GRABBIT_SITES],
            })
            reply.link = typeof frame?.result === "string" ? frame.result : ""
        }
    } catch (e) {
        // Pages like chrome:// and the extension store can't be read by any extension.
        reply.error = String(e.message || e)
    }
    port?.postMessage(reply)
}

chrome.runtime.onStartup.addListener(connect)
chrome.runtime.onInstalled.addListener(connect)
chrome.runtime.onMessage.addListener((message, _sender, send) => {
    if (message === "status") send(state)
    if (message === "reconnect") { retryDelay = 1000; connect(); send(state) }
})
connect()
