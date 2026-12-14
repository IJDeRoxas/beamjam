defmodule BeamjamWeb.RoomLive.Show do
  use BeamjamWeb, :live_view

  alias Beamjam.Repo
  alias Beamjam.Rooms
  alias Beamjam.YouTube

  @per_page 10

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {@room.name}
        <:subtitle>Hosted by {@room.user.email}</:subtitle>
        <:actions>
          <.button id="share-room-button" phx-click="show_share">
            <.icon name="hero-share" /> Share
          </.button>
          <.button navigate={~p"/rooms"}>
            <.icon name="hero-arrow-left" />
          </.button>
          <.button
            :if={@current_scope && @current_scope.user && @current_scope.user.id == @room.user_id}
            variant="primary"
            navigate={~p"/rooms/#{@room.slug}/edit"}
          >
            <.icon name="hero-pencil-square" /> Edit room
          </.button>
        </:actions>
      </.header>

      <div
        :if={@show_share}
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
              class="rounded-lg p-1 text-zinc-400 transition hover:bg-zinc-100 hover:text-zinc-600 dark:hover:bg-zinc-800 dark:hover:text-zinc-200"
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

      <div class="mt-6 grid gap-6 lg:grid-cols-2">
        <section
          id="player-panel"
          class="flex h-[540px] max-h-[70dvh] flex-col overflow-hidden rounded-xl bg-slate-100 p-4 dark:bg-slate-800"
        >
          <h2 class="mb-3 shrink-0 text-lg font-semibold">Now playing</h2>

          <div class="flex min-h-0 flex-1 flex-col overflow-y-auto">
            <p id="now-playing-title" class="mb-2 shrink-0 truncate text-sm text-zinc-400">
              {cond do
                @current_song -> @current_song.title
                @playlist_empty -> "Nothing queued yet"
                true -> "Playlist finished - press play or next to start over"
              end}
            </p>

            <div
              id="youtube-player"
              class="my-auto aspect-video w-full"
              phx-hook=".YouTubePlayer"
              phx-update="ignore"
              data-video-id={@current_song && @current_song.youtube_id}
              data-song-id={@current_song && @current_song.id}
              data-position={if @current_song, do: @current_song.playback_seconds, else: 0}
              data-playing={to_string(@room.is_playing)}
              data-position-url={~p"/rooms/#{@room.slug}/position"}
            >
            </div>

            <script :type={Phoenix.LiveView.ColocatedHook} name=".YouTubePlayer">
              export default {
                mounted() {
                  this.remote = false
                  this.ready = false
                  this.songId = this.el.dataset.songId || null
                  this.pendingPlaying = this.el.dataset.playing === "true"
                  this.lastSaved = null

                  // The server pushes the current song whenever the queue changes.
                  this.handleEvent("player:load", ({song_id, video_id, position, playing}) => {
                    this.pendingPlaying = playing

                    if (song_id === this.songId && this.player) {
                      // Same song, e.g. looping a one-song queue: restart if it ended.
                      if (this.ready && this.player.getPlayerState() === window.YT.PlayerState.ENDED) {
                        this.player.seekTo(position || 0, true)
                      }
                      this.applyState(playing)
                      return
                    }

                    this.savePosition()
                    this.lastSaved = null
                    this.songId = song_id

                    if (this.player) {
                      if (!this.ready) {
                        // The player is still booting: load the latest song once it is ready.
                        this.pendingLoad = {videoId: video_id, position: position || 0, playing}
                      } else if (playing) {
                        this.player.loadVideoById({videoId: video_id, startSeconds: position || 0})
                        this.applyState(playing)
                      } else {
                        this.player.cueVideoById({videoId: video_id, startSeconds: position || 0})
                        this.applyState(playing)
                      }
                    } else {
                      this.createPlayer(video_id, position || 0)
                    }
                  })

                  this.handleEvent("player:clear", () => {
                    this.savePosition()
                    this.lastSaved = null
                    this.songId = null
                    if (this.player && this.player.stopVideo) this.player.stopVideo()
                  })

                  this.handleEvent("player:apply", ({playing}) => {
                    this.pendingPlaying = playing
                    if (this.ready) this.applyState(playing)
                  })

                  // Persist the timestamp regularly so a refresh or a closed
                  // tab resumes close to where playback stopped.
                  this.saveTimer = setInterval(() => this.savePosition(), 5000)
                  this.saveOnHide = () => {
                    if (document.visibilityState === "hidden") this.savePosition({beacon: true})
                  }
                  this.saveOnPageHide = () => this.savePosition({beacon: true})
                  document.addEventListener("visibilitychange", this.saveOnHide)
                  window.addEventListener("pagehide", this.saveOnPageHide)

                  if (this.songId) {
                    this.createPlayer(
                      this.el.dataset.videoId,
                      parseInt(this.el.dataset.position || "0", 10)
                    )
                  }
                },

                createPlayer(videoId, startAt) {
                  const iframe = document.createElement("iframe")
                  iframe.id = "youtube-iframe"
                  iframe.className = "h-full w-full rounded-lg"
                  iframe.title = "YouTube player"
                  iframe.allow = "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                  iframe.allowFullscreen = true
                  // Use the real page origin (LAN IP, localhost, production host),
                  // otherwise YouTube rejects the player when the configured
                  // endpoint URL differs from the address in the browser.
                  iframe.src = `https://www.youtube.com/embed/${videoId}?enablejsapi=1&origin=${encodeURIComponent(window.location.origin)}`
                  this.el.appendChild(iframe)

                  this.ensureApi().then(() => {
                    this.player = new window.YT.Player(iframe, {
                      events: {
                        onReady: () => {
                          this.ready = true

                          if (this.pendingLoad) {
                            const {videoId, position, playing} = this.pendingLoad
                            this.pendingLoad = null
                            if (playing) this.player.loadVideoById({videoId, startSeconds: position})
                            else this.player.cueVideoById({videoId, startSeconds: position})
                            this.applyState(playing)
                          } else {
                            if (startAt > 0) this.player.seekTo(startAt, true)
                            if (this.pendingPlaying) this.applyState(true)
                          }
                        },
                        onStateChange: (event) => this.onStateChange(event)
                      }
                    })
                  })
                },

                onStateChange(event) {
                  const state = event.data

                  if (!this.remote) {
                    if (state === window.YT.PlayerState.PLAYING) {
                      this.pushEvent("playback", {playing: true})
                    } else if (state === window.YT.PlayerState.PAUSED) {
                      this.pushEvent("playback", {playing: false})
                    } else if (state === window.YT.PlayerState.ENDED) {
                      this.savePosition()
                      this.pushEvent("song_ended", {song_id: this.songId})
                    }
                  }

                  this.savePosition()
                },

                savePosition({beacon = false} = {}) {
                  if (!this.songId || !this.player || !this.player.getCurrentTime) return
                  const seconds = Math.max(0, Math.floor(this.player.getCurrentTime()))
                  if (seconds === this.lastSaved) return
                  this.lastSaved = seconds
                  const payload = {song_id: this.songId, seconds}

                  // During unload the socket may be gone, so fall back to a
                  // beacon request that survives the page going away.
                  if (beacon && navigator.sendBeacon) {
                    const body = new URLSearchParams({...payload, _csrf_token: this.csrfToken()})
                    navigator.sendBeacon(this.el.dataset.positionUrl, body)
                  } else {
                    this.pushEvent("playback_position", payload)
                  }
                },

                csrfToken() {
                  return document.querySelector("meta[name='csrf-token']").getAttribute("content")
                },

                applyState(playing) {
                  this.pendingPlaying = playing
                  if (!this.player || !this.ready) return
                  this.remote = true
                  if (playing) this.player.playVideo()
                  else this.player.pauseVideo()
                  setTimeout(() => { this.remote = false }, 800)
                },

                ensureApi() {
                  if (window.YT && window.YT.Player) return Promise.resolve()
                  if (!window.__youtubeIframeApi) {
                    window.__youtubeIframeApi = new Promise((resolve) => {
                      const previous = window.onYouTubeIframeAPIReady
                      window.onYouTubeIframeAPIReady = () => {
                        if (previous) previous()
                        resolve()
                      }
                      const script = document.createElement("script")
                      script.src = "https://www.youtube.com/iframe_api"
                      document.head.appendChild(script)
                    })
                  }
                  return window.__youtubeIframeApi
                },

                destroyed() {
                  this.savePosition()
                  clearInterval(this.saveTimer)
                  document.removeEventListener("visibilitychange", this.saveOnHide)
                  window.removeEventListener("pagehide", this.saveOnPageHide)
                  if (this.player && this.player.destroy) {
                    try { this.player.destroy() } catch (_error) {}
                  }
                }
              }
            </script>

            <div id="player-controls" class="mt-3 flex shrink-0 flex-wrap items-center gap-2">
              <button
                id="shuffle-button"
                type="button"
                phx-click="toggle_shuffle"
                aria-pressed={to_string(@room.shuffle)}
                title="Shuffle the next song"
                class={control_class(@room.shuffle)}
              >
                <.icon name="hero-arrows-right-left" class="size-4" /> Shuffle
              </button>

              <button
                id="play-pause-button"
                type="button"
                phx-click="toggle_playback"
                disabled={@playlist_empty}
                aria-label={if @room.is_playing, do: "Pause", else: "Play"}
                class={control_class(:primary)}
              >
                <.icon
                  name={if @room.is_playing, do: "hero-pause", else: "hero-play"}
                  class="size-4"
                />
              </button>

              <button
                id="next-button"
                type="button"
                phx-click="next"
                disabled={@playlist_empty}
                aria-label="Next"
                title="Play the next song"
                class={control_class(false)}
              >
                <.icon name="hero-forward" class="size-4" />
              </button>

              <button
                id="discover-button"
                type="button"
                phx-click="toggle_discover"
                disabled={@playlist_empty}
                aria-pressed={to_string(@room.discover)}
                title="Discover similar songs and add them to the room"
                class={control_class(@room.discover)}
              >
                <.icon name="hero-sparkles" class="size-4" /> Discover
              </button>
            </div>
          </div>
        </section>

        <section
          id="search-panel"
          class="flex h-[540px] max-h-[70dvh] flex-col overflow-hidden rounded-xl bg-slate-100 p-4 dark:bg-slate-800"
        >
          <h2 class="mb-3 shrink-0 text-lg font-semibold">Search songs</h2>

          <.form
            for={@search_form}
            id="song-search-form"
            phx-change="search"
            phx-submit="search"
            class="shrink-0"
          >
            <.input
              field={@search_form[:query]}
              type="search"
              label="Search songs"
              placeholder="Search YouTube..."
              autocomplete="off"
              phx-debounce="500"
            />
          </.form>

          <p :if={@search_error} id="search-error" class="mt-3 shrink-0 text-sm text-amber-500">
            {@search_error}
          </p>

          <ul
            id="search-results"
            phx-update="stream"
            class="mt-3 min-h-0 flex-1 divide-y divide-zinc-200 overflow-y-auto dark:divide-zinc-700"
          >
            <li id="search-results-empty" class="hidden py-2 text-sm text-zinc-500 only:block">
              Search for a song to add it to the queue.
            </li>
            <li
              :for={{dom_id, item} <- @streams.search_results}
              id={dom_id}
              class="flex items-center gap-3 py-2"
            >
              <img
                :if={item.thumbnail_url}
                src={item.thumbnail_url}
                alt=""
                class="h-12 w-20 shrink-0 rounded object-cover"
              />
              <span class="min-w-0 flex-1 truncate text-sm">{item.title}</span>
              <button
                type="button"
                id={"add-song-#{item.youtube_id}"}
                phx-click="add_song"
                phx-value-youtube_id={item.youtube_id}
                phx-value-title={item.title}
                phx-value-thumbnail_url={item.thumbnail_url}
                class="shrink-0 rounded-lg border border-zinc-300 px-3 py-1.5 text-xs transition hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
              >
                Add
              </button>
            </li>
          </ul>

          <nav
            :if={@search_page > 1 || @search_has_next}
            id="search-pagination"
            class="mt-3 flex shrink-0 items-center gap-3 text-sm"
          >
            <button
              :if={@search_page > 1}
              id="search-prev"
              phx-click="search_page"
              phx-value-page={@search_page - 1}
              class="rounded-lg border border-zinc-300 px-3 py-1.5 text-xs transition hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
            >
              Previous
            </button>
            <span class="text-xs text-zinc-500">Page {@search_page}</span>
            <button
              :if={@search_has_next}
              id="search-next"
              phx-click="search_page"
              phx-value-page={@search_page + 1}
              class="rounded-lg border border-zinc-300 px-3 py-1.5 text-xs transition hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
            >
              Next
            </button>
          </nav>
        </section>

        <section id="queue-panel" class="rounded-xl bg-slate-100 p-4 dark:bg-slate-800 lg:col-span-2">
          <div class="mb-3 flex items-center justify-between gap-3">
            <h2 class="text-lg font-semibold">Queue</h2>
            <span
              :if={@room.discover}
              id="discover-badge"
              class="inline-flex items-center gap-1.5 rounded-full bg-brand/15 px-2.5 py-1 text-xs font-medium text-brand"
            >
              <.icon name="hero-sparkles" class="size-3.5" /> Discover mode
            </span>
          </div>

          <ol
            id="queue"
            phx-update="stream"
            phx-hook="SortableQueue"
            data-current-id={@current_song && @current_song.id}
            class="max-h-96 divide-y divide-zinc-200 overflow-y-auto [counter-reset:queue] dark:divide-zinc-800"
          >
            <li id="queue-empty" class="hidden py-2 text-sm text-zinc-500 only:block">
              No songs queued yet.
            </li>
            <li
              :for={{dom_id, song} <- @streams.queue}
              id={dom_id}
              data-song-id={song.id}
              data-current={song.id == (@current_song && @current_song.id)}
              class={[
                "flex items-center gap-3 py-2 text-sm transition",
                song.id == (@current_song && @current_song.id) &&
                  "rounded-lg bg-brand/10 px-2 ring-1 ring-brand/30 ring-inset",
                song.played_at && song.id != (@current_song && @current_song.id) && "opacity-40"
              ]}
            >
              <%!-- CSS counter numbers the stream items 1..N, regardless of stored position --%>
              <span class="w-6 text-right text-xs text-zinc-500 [counter-increment:queue] before:content-[counter(queue)]"></span>
              <button
                type="button"
                class="drag-handle shrink-0 cursor-grab text-zinc-500 transition hover:text-zinc-300 active:cursor-grabbing"
                aria-label="Drag to reorder"
              >
                <.icon name="hero-bars-3" class="size-4" />
              </button>
              <span class="min-w-0 flex-1 truncate">{song.title}</span>
              <span
                :if={song.id == (@current_song && @current_song.id)}
                class="flex h-4 shrink-0 items-end gap-0.5"
                aria-label="Now playing"
              >
                <span class="h-2 w-0.5 origin-bottom animate-eq rounded-full bg-brand"></span>
                <span class="h-4 w-0.5 origin-bottom animate-eq rounded-full bg-brand [animation-delay:150ms]"></span>
                <span class="h-3 w-0.5 origin-bottom animate-eq rounded-full bg-brand [animation-delay:300ms]"></span>
              </span>
              <button
                type="button"
                id={"remove-song-#{song.id}"}
                phx-click="remove_song"
                phx-value-song_id={song.id}
                aria-label="Remove song"
                title="Remove from queue"
                class="shrink-0 rounded-lg p-1 text-zinc-500 transition hover:bg-zinc-200 hover:text-zinc-700 dark:hover:bg-zinc-700 dark:hover:text-zinc-200"
              >
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </li>
          </ol>
        </section>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    room =
      slug
      |> Rooms.get_room_by_slug!()
      |> Repo.preload(:user)

    current_song = Rooms.current_song(room)
    playlist = Rooms.list_playlist(room)

    if connected?(socket), do: Rooms.subscribe_room(room)

    socket =
      socket
      |> assign(:page_title, room.name)
      |> assign(:room, room)
      |> assign(:share_url, BeamjamWeb.Endpoint.url() <> ~p"/rooms/#{room.slug}")
      |> assign(:show_share, false)
      |> assign(:search_form, to_form(%{"query" => ""}, as: :search))
      |> assign(:search_query, "")
      |> assign(:search_page, 1)
      |> assign(:search_tokens, %{1 => nil})
      |> assign(:search_has_next, false)
      |> assign(:search_error, nil)
      |> stream(:queue, playlist)
      |> stream(:search_results, [])
      |> assign(:current_song, current_song)
      |> assign(:playlist_empty, playlist == [])
      |> assign(:player_song_id, current_song && current_song.id)

    {:ok, socket}
  end

  @impl true
  def handle_event("search", %{"search" => %{"query" => query}}, socket) do
    socket =
      socket
      |> assign(:search_form, to_form(%{"query" => query}, as: :search))
      |> assign(:search_query, query)
      |> assign(:search_page, 1)
      |> assign(:search_tokens, %{1 => nil})

    {:noreply, run_search(socket, nil)}
  end

  def handle_event("search_page", %{"page" => page}, socket) do
    page = String.to_integer(page)
    token = Map.get(socket.assigns.search_tokens, page)

    if token || page == 1 do
      {:noreply, socket |> assign(:search_page, page) |> run_search(token)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("add_song", params, socket) do
    attrs = Map.take(params, ["youtube_id", "title", "thumbnail_url"])

    case Rooms.add_song(socket.assigns.room, attrs) do
      {:ok, _song} ->
        Rooms.broadcast_room(socket.assigns.room, :queue_updated)
        {:noreply, refresh_room(socket)}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Could not add that song to the queue.")}
    end
  end

  def handle_event("next", _params, socket), do: play_next(socket)

  def handle_event("song_ended", %{"song_id" => song_id}, socket) do
    current = socket.assigns.current_song

    if current && to_string(current.id) == to_string(song_id) do
      socket = maybe_top_up(socket)

      case Rooms.advance_queue(socket.assigns.room, song_id) do
        {:ok, _song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, refresh_room(socket)}

        {:error, :end_of_playlist} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, refresh_room(socket)}

        {:error, _reason} ->
          {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle_playback", _params, socket) do
    room = socket.assigns.room

    case Rooms.toggle_playback(room) do
      {:ok, song} ->
        if song_changed?(socket, song) do
          Rooms.broadcast_room(room, :queue_updated)
          Rooms.broadcast_room(room, :playback)
          {:noreply, refresh_room(socket)}
        else
          Rooms.broadcast_room(room, :playback)
          {:noreply, assign(socket, :room, %{room | is_playing: not room.is_playing})}
        end

      {:error, :empty_queue} ->
        {:noreply, socket}
    end
  end

  def handle_event("toggle_shuffle", _params, socket) do
    case Rooms.set_shuffle(socket.assigns.room, not socket.assigns.room.shuffle) do
      {:ok, room} ->
        Rooms.broadcast_room(room, :settings)
        {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}

      {:error, _changeset} ->
        {:noreply, socket}
    end
  end

  def handle_event("toggle_discover", _params, socket) do
    case Rooms.set_discover(socket.assigns.room, not socket.assigns.room.discover) do
      {:ok, room} ->
        Rooms.broadcast_room(room, :settings)
        socket = assign(socket, :room, merge_settings(socket.assigns.room, room))

        socket =
          if room.discover do
            case Rooms.maybe_discover(room) do
              {:ok, count} when count > 0 ->
                Rooms.broadcast_room(room, :queue_updated)
                refresh_room(socket)

              {:error, _reason} ->
                put_flash(
                  socket,
                  :error,
                  "Could not discover songs right now. Check the YouTube API configuration."
                )

              _ ->
                socket
            end
          else
            socket
          end

        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, socket}
    end
  end

  def handle_event("remove_song", %{"song_id" => song_id}, socket) do
    case Rooms.remove_song(socket.assigns.room, song_id) do
      {:ok, _song} ->
        Rooms.broadcast_room(socket.assigns.room, :queue_updated)
        {:noreply, refresh_room(socket)}

      {:error, :not_found} ->
        {:noreply, socket}
    end
  end

  def handle_event("reorder_queue", %{"song_ids" => song_ids}, socket) do
    case Rooms.reorder_queue(socket.assigns.room, song_ids) do
      {:ok, _} ->
        Rooms.broadcast_room(socket.assigns.room, :queue_updated)
        {:noreply, socket}

      {:error, :stale_queue} ->
        # The queue changed elsewhere while dragging: resync with the server.
        {:noreply, refresh_room(socket)}
    end
  end

  def handle_event("show_share", _params, socket) do
    {:noreply, assign(socket, :show_share, true)}
  end

  def handle_event("hide_share", _params, socket) do
    {:noreply, assign(socket, :show_share, false)}
  end

  def handle_event("playback_position", %{"song_id" => song_id, "seconds" => seconds}, socket)
      when is_number(seconds) do
    _ = Rooms.save_song_position(socket.assigns.room, song_id, trunc(seconds))
    {:noreply, socket}
  end

  def handle_event("playback", %{"playing" => playing}, socket) do
    case Rooms.set_playing(socket.assigns.room, playing) do
      {:ok, room} ->
        Rooms.broadcast_room(room, :playback)
        {:noreply, assign(socket, :room, %{socket.assigns.room | is_playing: room.is_playing})}

      {:error, _changeset} ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:queue_updated, _room}, socket) do
    {:noreply, refresh_room(socket)}
  end

  def handle_info({:playback, room}, socket) do
    socket =
      socket
      |> assign(:room, %{socket.assigns.room | is_playing: room.is_playing})
      |> push_event("player:apply", %{playing: room.is_playing})

    {:noreply, socket}
  end

  def handle_info({:settings, room}, socket) do
    {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}
  end

  defp play_next(socket) do
    case Rooms.next_song(socket.assigns.room) do
      {:ok, _song} ->
        Rooms.broadcast_room(socket.assigns.room, :queue_updated)
        {:noreply, refresh_room(socket)}

      {:error, :empty_queue} ->
        {:noreply, socket}
    end
  end

  defp song_changed?(socket, song) do
    (socket.assigns.current_song && socket.assigns.current_song.id) != (song && song.id)
  end

  # While Discover is on, keep a few songs queued ahead of the current one.
  defp maybe_top_up(socket) do
    if socket.assigns.room.discover do
      case Rooms.maybe_discover(socket.assigns.room) do
        {:ok, count} when count > 0 -> refresh_room(socket)
        _ -> socket
      end
    else
      socket
    end
  end

  defp merge_settings(current, updated) do
    %{current | shuffle: updated.shuffle, discover: updated.discover}
  end

  defp control_class(:primary) do
    "inline-flex items-center justify-center gap-1.5 rounded-lg border border-brand bg-brand px-2.5 py-1.5 text-xs font-medium text-white transition hover:bg-brand/90 disabled:cursor-not-allowed disabled:opacity-40"
  end

  defp control_class(active?) do
    [
      "inline-flex items-center justify-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-xs font-medium transition disabled:cursor-not-allowed disabled:opacity-40",
      if(active?,
        do: "border-brand bg-brand text-white hover:bg-brand/90",
        else:
          "border-zinc-300 text-zinc-600 hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:text-zinc-300 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
      )
    ]
  end

  defp run_search(socket, token) do
    case YouTube.search(socket.assigns.search_query, token, @per_page) do
      {:ok, %{items: items, next_page_token: next, prev_page_token: prev}} ->
        page = socket.assigns.search_page
        tokens = socket.assigns.search_tokens
        tokens = if next, do: Map.put(tokens, page + 1, next), else: Map.delete(tokens, page + 1)
        tokens = if prev, do: Map.put(tokens, page - 1, prev), else: tokens

        socket
        |> assign(:search_has_next, not is_nil(next))
        |> assign(:search_tokens, tokens)
        |> assign(:search_error, nil)
        |> stream(:search_results, items, reset: true)

      {:error, :missing_api_key} ->
        socket
        |> assign(
          :search_error,
          "YouTube search is not configured. Set YOUTUBE_API_KEY to enable it."
        )
        |> stream(:search_results, [], reset: true)

      {:error, _reason} ->
        socket
        |> assign(:search_error, "Could not search YouTube right now. Please try again.")
        |> stream(:search_results, [], reset: true)
    end
  end

  defp refresh_room(socket) do
    room =
      socket.assigns.room.slug
      |> Rooms.get_room_by_slug!()
      |> Repo.preload(:user)

    playlist = Rooms.list_playlist(room)
    current_song = Rooms.current_song(room)

    socket
    |> assign(:room, room)
    |> stream(:queue, playlist, reset: true)
    |> assign(:current_song, current_song)
    |> assign(:playlist_empty, playlist == [])
    |> maybe_push_player_load(current_song)
  end

  defp maybe_push_player_load(socket, nil) do
    if socket.assigns.player_song_id do
      socket
      |> assign(:player_song_id, nil)
      |> push_event("player:clear", %{})
    else
      socket
    end
  end

  defp maybe_push_player_load(socket, song) do
    if socket.assigns.player_song_id == song.id do
      socket
    else
      socket
      |> assign(:player_song_id, song.id)
      |> push_event("player:load", %{
        song_id: song.id,
        video_id: song.youtube_id,
        position: song.playback_seconds,
        playing: socket.assigns.room.is_playing
      })
    end
  end
end
