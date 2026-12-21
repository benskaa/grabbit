const status = document.getElementById("status")
const title = document.getElementById("title")
const detail = document.getElementById("detail")
const retry = document.getElementById("retry")

function render(state) {
    if (state?.connected) {
        status.className = "status ok"
        title.textContent = "Connected to Grabbit"
        detail.textContent = "Point at a post and press Grabbit's shortcut (⌃⌥S unless you changed it)."
        retry.hidden = true
        return
    }
    status.className = "status bad"
    title.textContent = "Grabbit app not found"
    const missingHost = /not found|forbidden|native messaging host/i.test(state?.error || "")
    detail.textContent = missingHost
        ? "Open the Grabbit app once. It connects itself to this browser. Then restart the browser."
        : (state?.error || "Open the Grabbit app, then try again.")
    retry.hidden = false
}

chrome.runtime.sendMessage("status", render)
retry.addEventListener("click", () => {
    title.textContent = "Connecting …"
    chrome.runtime.sendMessage("reconnect", () => setTimeout(() => chrome.runtime.sendMessage("status", render), 800))
})
