// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/beamjam"
import Sortable from "../vendor/sortablejs"
import topbar from "../vendor/topbar"

// Lets listeners drag songs in the queue to reorder them. The new order is
// pushed to the LiveView, which persists it and re-streams the queue.
const SortableQueue = {
  mounted() {
    this.sortable = new Sortable(this.el, {
      animation: 150,
      handle: ".drag-handle",
      filter: "#queue-empty",
      disabled: this.el.dataset.sortable !== "true",
      onEnd: () => {
        const songIds = [...this.el.querySelectorAll("[data-song-id]")].map(el => el.dataset.songId)
        this.pushEvent("reorder_queue", {song_ids: songIds})
      },
    })

    this.center(this.el.dataset.currentId)
    this.handleEvent("player:load", ({song_id}) => this.center(song_id))
  },
  // Keeps the current song in the middle of the queue viewport.
  center(songId) {
    if (!songId) return
    const item = this.el.querySelector(`[data-song-id="${songId}"]`)
    if (!item) return
    const list = this.el.getBoundingClientRect()
    const row = item.getBoundingClientRect()
    this.el.scrollTo({
      top: this.el.scrollTop + (row.top - list.top) - this.el.clientHeight / 2 + row.height / 2,
      behavior: "smooth",
    })
  },
  // DJ mode can flip while the hook stays mounted.
  updated() {
    if (this.sortable) this.sortable.option("disabled", this.el.dataset.sortable !== "true")
  },
  destroyed() {
    if (this.sortable) this.sortable.destroy()
  },
}

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, SortableQueue},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// Flash toasts on regular (non-LiveView) pages have no hook to dismiss them,
// so fade them out here. Inside LiveViews the .FlashAutoHide hook handles it
// and also clears the server-side flash.
const autoHideFlashes = () => {
  document.querySelectorAll("[role='alert']:not([phx-hook])").forEach(el => {
    let timer

    const hide = () => {
      el.classList.add("opacity-0", "transition-opacity", "duration-300")
      setTimeout(() => el.remove(), 300)
    }
    const start = () => {
      clearTimeout(timer)
      timer = setTimeout(hide, 5000)
    }

    el.addEventListener("mouseenter", () => clearTimeout(timer))
    el.addEventListener("mouseleave", start)
    start()
  })
}

if (document.readyState === "loading") {
  window.addEventListener("DOMContentLoaded", autoHideFlashes)
} else {
  autoHideFlashes()
}

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

