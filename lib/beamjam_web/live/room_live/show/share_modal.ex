defmodule BeamjamWeb.RoomLive.Show.ShareModal do
  @moduledoc """
  The share-room modal with its copy-to-clipboard hook.
  """
  use BeamjamWeb, :html

  attr :share_url, :string, required: true

  def share_modal(assigns) do
    ~H"""
    <div
      id="share-modal"
      class="fixed inset-0 z-50 flex items-center justify-center p-4"
      phx-window-keydown="hide_share"
      phx-key="escape"
    >
      <div
        class="absolute inset-0 bg-black/60 backdrop-blur-sm"
        phx-click="hide_share"
        aria-hidden="true"
      >
      </div>

      <div class="relative w-full max-w-md animate-modal-in rounded-2xl bg-white p-6 shadow-2xl ring-1 ring-black/5 dark:bg-zinc-900 dark:ring-white/10">
        <div class="flex items-start justify-between gap-4">
          <div>
            <h3 class="text-lg font-semibold">Share this room</h3>
            <p class="mt-1 text-sm text-zinc-500">
              Anyone with the link can listen along, queue songs and skip tracks.
            </p>
          </div>
          <button
            type="button"
            id="close-share-modal"
            phx-click="hide_share"
            aria-label="Close"
            class="inline-flex items-center justify-center rounded-lg p-1 text-zinc-400 transition hover:bg-zinc-100 hover:text-zinc-600 dark:hover:bg-zinc-800 dark:hover:text-zinc-200"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>

        <div class="mt-5">
          <label
            for="share-url"
            class="text-xs font-semibold uppercase tracking-wide text-zinc-500"
          >
            Room link
          </label>
          <div class="mt-2 flex items-center gap-2">
            <input
              id="share-url"
              type="text"
              readonly
              value={@share_url}
              class="min-w-0 flex-1 rounded-lg border border-zinc-300 bg-zinc-50 px-3 py-2 text-sm text-zinc-700 outline-none focus:border-brand focus:ring-2 focus:ring-brand/20 dark:border-zinc-600 dark:bg-zinc-800 dark:text-zinc-200"
            />
            <button
              id="copy-share-url"
              type="button"
              phx-hook=".CopyLink"
              data-url={@share_url}
              class="btn btn-primary shrink-0"
            >
              <.icon name="hero-clipboard" class="size-4" />
              <span data-copy-label>Copy</span>
            </button>
          </div>
          <p class="mt-3 text-xs text-zinc-500">
            The queue is shared: songs you add show up live for every listener in the room.
          </p>
        </div>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyLink">
        export default {
          mounted() {
            this.label = this.el.querySelector("[data-copy-label]")

            this.onClick = async () => {
              try {
                await navigator.clipboard.writeText(this.el.dataset.url)
              } catch (_error) {
                // Clipboard API needs a secure context; fall back to selecting the input.
                const input = document.getElementById("share-url")
                if (input) {
                  input.select()
                  document.execCommand("copy")
                }
              }

              if (!this.label) return
              clearTimeout(this.timer)
              this.label.textContent = "Copied!"
              this.timer = setTimeout(() => { this.label.textContent = "Copy" }, 1500)
            }

            this.el.addEventListener("click", this.onClick)
          },

          destroyed() {
            this.el.removeEventListener("click", this.onClick)
            clearTimeout(this.timer)
          }
        }
      </script>
    </div>
    """
  end
end
