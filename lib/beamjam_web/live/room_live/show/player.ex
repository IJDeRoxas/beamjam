defmodule BeamjamWeb.RoomLive.Show.Player do
  @moduledoc """
  The "Now playing" panel: YouTube player, playback controls and host settings.
  """
  use BeamjamWeb, :html

  attr :room, Beamjam.Rooms.Room, required: true
  attr :current_song, :any, default: nil
  attr :position, :integer, default: 0
  attr :playlist_empty, :boolean, required: true
  attr :is_host, :boolean, required: true
  attr :can_queue, :boolean, required: true
  attr :presence_token, :string, required: true

  def player(assigns) do
    ~H"""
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

        <div class="relative my-auto w-full">
          <div
            id="youtube-player"
            class="relative aspect-video w-full overflow-hidden rounded-lg bg-black"
            phx-hook=".YouTubePlayer"
            phx-update="ignore"
            data-video-id={@current_song && @current_song.youtube_id}
            data-song-id={@current_song && @current_song.id}
            data-position={@position}
            data-playing={to_string(@room.is_playing)}
            data-position-url={~p"/rooms/#{@room.slug}/position"}
            data-presence-token={@presence_token}
          >
            <%!-- Per-viewer blinds: purely local, the video keeps playing
            underneath while the slats cover it. The hook manages this
            subtree (phx-update="ignore"), so no server state is involved. --%>
            <div
              id="blinds-overlay"
              class="pointer-events-none absolute inset-0 z-10 flex flex-col"
              aria-hidden="true"
            >
              <div
                :for={index <- 1..12}
                class="blinds-slat flex-1 origin-top scale-y-0 bg-slate-950 transition-transform duration-500 ease-in-out"
                style={"transition-delay: #{(index - 1) * 30}ms"}
              >
              </div>
            </div>

            <button
              id="blinds-toggle"
              type="button"
              class="absolute right-2 top-2 z-20 inline-flex items-center justify-center rounded-full bg-black/60 p-1.5 text-white backdrop-blur transition hover:bg-black/80 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-white"
              aria-pressed="false"
              aria-label="Close blinds"
              title="Close blinds"
            >
              <span data-blinds-icon="close">
                <.icon name="hero-eye-slash" class="size-4" />
              </span>
              <span data-blinds-icon="open" class="hidden">
                <.icon name="hero-eye" class="size-4" />
              </span>
            </button>

            <%!-- Autoplay prompt: browsers block audio until the first user
            gesture. The hook reveals it when playback could not start. --%>
            <div id="autoplay-prompt" class="absolute inset-0 z-30 hidden">
              <button
                id="autoplay-prompt-button"
                type="button"
                class="flex h-full w-full flex-col items-center justify-center gap-3 bg-black/60 text-white"
                aria-label="Click to play"
              >
                <span class="flex size-14 items-center justify-center rounded-full bg-white/90 text-slate-900 shadow-lg">
                  <.icon name="hero-play" class="size-7" />
                </span>
                <span class="text-sm font-medium">Click to play</span>
              </button>
            </div>
          </div>

          <%!-- DJ mode: visitors can watch but not pause, seek or press the
          YouTube controls. The server also rejects their playback events. --%>
          <div
            :if={not @can_queue}
            id="youtube-shield"
            class="group absolute inset-0 z-10 flex cursor-not-allowed items-center justify-center rounded-lg"
            title="DJ mode is on: only the host controls playback"
          >
            <span class="pointer-events-none flex items-center gap-1.5 rounded-full bg-black/70 px-3 py-1.5 text-xs font-medium text-white opacity-0 transition-opacity duration-200 group-hover:opacity-100">
              <.icon name="hero-lock-closed" class="size-3.5" /> Host controls playback
            </span>
          </div>
        </div>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".YouTubePlayer">
          export default {
            mounted() {
              this.remote = false
              this.ready = false
              this.waitingForGesture = false
              this.songId = this.el.dataset.songId || null
              this.pendingPlaying = this.el.dataset.playing === "true"
              this.lastSaved = null
              this.isLeader = false
              this.listenerCount = 0
              this.hasPlayed = false
              this.syncPosition = null
              this.syncAt = 0
              this.pendingResync = null
              this.targetVolume = 100
              this.fadeTimer = null
              this.pendingFadeDone = null
              this.playbackRate = 1
              this.alignOnPlay = false
              this.songDuration = null

              this.setupBlinds()
              this.setupAutoplay()

              // The server pushes the current song whenever the queue changes.
              this.handleEvent("player:load", ({song_id, video_id, position, playing}) => {
                this.pendingPlaying = playing
                this.trackPlaying(position || 0, playing)

                if (String(song_id) === String(this.songId) && this.player) {
                  // Same song, e.g. looping a one-song queue: restart if it ended.
                  if (this.ready && this.player.getPlayerState() === window.YT.PlayerState.ENDED) {
                    this.player.seekTo(position || 0, true)
                    this.setSyncPoint(position || 0)
                    this.alignOnPlay = playing
                    this.songDuration = null
                    this.resetRate()
                  }
                  this.applyPlayback(playing)
                  return
                }

                this.savePosition()
                this.lastSaved = null
                this.songId = song_id
                this.hasPlayed = false
                this.alignOnPlay = playing
                this.songDuration = null
                this.resetRate()
                this.setSyncPoint(position || 0)

                if (this.player) {
                  if (!this.ready) {
                    // The player is still booting: load the latest song once it is ready.
                    this.pendingLoad = {videoId: video_id, position: position || 0, playing}
                  } else if (playing) {
                    this.player.loadVideoById({videoId: video_id, startSeconds: position || 0})
                    this.applyPlayback(playing)
                  } else {
                    this.player.cueVideoById({videoId: video_id, startSeconds: position || 0})
                    this.applyPlayback(playing)
                  }
                } else {
                  this.createPlayer(video_id, position || 0)
                }
              })

              this.handleEvent("player:clear", () => {
                this.savePosition()
                this.lastSaved = null
                this.songId = null
                this.syncPosition = null
                this.positionBase = 0
                this.playingSince = null
                this.hideAutoplayPrompt()
                if (this.player && this.player.stopVideo) this.player.stopVideo()
              })

              this.handleEvent("player:apply", ({playing}) => {
                // Only re-anchor the timeline when the state actually flips:
                // a repeated "playing" event must not rewind the projection.
                const changed = playing !== this.pendingPlaying
                this.pendingPlaying = playing
                this.setPlaying(playing)
                if (changed) this.adjustSyncPoint(playing)
                if (!playing) this.hideAutoplayPrompt()
                if (this.ready) this.applyPlayback(playing)
              })

              // The leader shares its player's time; every viewer keeps the
              // latest point and corrects itself when it drifts away from it.
              this.handleEvent("player:sync", ({song_id, position}) => {
                if (this.songId == null || String(song_id) !== String(this.songId)) return
                this.setSyncPoint(position)
                this.checkDrift()
              })

              // Manual resync from the Sync button: jump this player to the
              // room's timestamp, whether the song is playing or paused.
              this.handleEvent("player:resync", ({song_id, position, playing}) => {
                if (this.songId == null || String(song_id) !== String(this.songId)) return

                const target = position || 0
                this.pendingPlaying = playing
                this.trackPlaying(target, playing)
                this.setSyncPoint(target)
                this.lastSaved = null

                if (!this.player || !this.ready) {
                  this.pendingResync = {position: target, playing}
                  return
                }

                this.seekTo(target, playing)
              })

              // The server tells us how many listeners are in the room and
              // whether we are the leader (the first one to join).
              this.handleEvent("listeners", ({count, leader}) => {
                this.listenerCount = count
                this.isLeader = leader
              })

              this.pushEvent("listener_sync", {})

              // Only the leader persists the timestamp regularly, so several
              // viewers never overwrite each other's position. Leadership
              // moves to the next listener when the leader leaves.
              this.saveTimer = setInterval(() => {
                if (this.isLeader) this.savePosition()
              }, 5000)

              // The leader broadcasts its position every second while the
              // room plays; viewers compare their player to the latest sync
              // point every second and seek when they drift too far.
              this.tickTimer = setInterval(() => this.tick(), 1000)
              this.syncTimer = setInterval(() => this.checkDrift(), 1000)
              this.saveOnHide = () => {
                if (document.visibilityState === "hidden") this.savePosition({beacon: true})
              }
              this.saveOnPageHide = () => this.savePosition({beacon: true})
              document.addEventListener("visibilitychange", this.saveOnHide)
              window.addEventListener("pagehide", this.saveOnPageHide)

              // Space toggles play/pause, except while typing or on controls.
              this.onKeydown = (event) => {
                if (event.code !== "Space" || event.repeat) return

                const target = event.target
                const tag = (target.tagName || "").toLowerCase()
                const onControl = ["input", "textarea", "select", "button", "a"].includes(tag)

                if (target.isContentEditable || onControl) return

                event.preventDefault()

                // Autoplay may have been blocked: the first space press
                // starts the video instead of toggling it.
                if (this.waitingForGesture) {
                  this.unlockAutoplay()
                } else {
                  this.pushEvent("toggle_playback", {})
                }
              }
              window.addEventListener("keydown", this.onKeydown)

              // Browsers can block autoplay until the user interacts: retry
              // on the first click so a loaded song starts playing.
              this.onGesture = (event) => {
                if (!this.waitingForGesture) return
                if (event.target.closest && event.target.closest("[phx-click]")) return
                this.unlockAutoplay()
              }
              document.addEventListener("click", this.onGesture)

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
              // Keep the iframe out of the tab order: visitors in DJ mode must
              // not reach YouTube's own keyboard shortcuts.
              iframe.tabIndex = -1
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
                        this.applyPlayback(playing)
                      } else {
                        if (startAt > 0) this.player.seekTo(startAt, true)
                        if (this.pendingPlaying) this.requestPlay()
                      }

                      // A resync arrived while the player was still booting.
                      if (this.pendingResync) {
                        const {position, playing} = this.pendingResync
                        this.pendingResync = null
                        this.seekTo(position, playing)
                      }
                    },
                    onStateChange: (event) => this.onStateChange(event)
                  }
                })
              })
            },

            onStateChange(event) {
              const state = event.data

              if (state === window.YT.PlayerState.PLAYING) {
                // Playback actually started: autoplay was not blocked after all.
                this.hasPlayed = true
                this.waitingForGesture = false
                this.hideAutoplayPrompt()
                this.trackDuration()

                // First play after a load: join the room's timeline instead
                // of whatever moment this client finished buffering.
                const aligned = this.alignOnPlay
                if (aligned) {
                  this.alignOnPlay = false
                  this.alignToSyncPoint()
                }

                // Give everyone an immediate reference instead of waiting for
                // the next one-second tick. After a seek, wait for it to land
                // so a stale timestamp is never broadcast.
                if (this.isLeader && this.pendingPlaying) {
                  if (aligned) setTimeout(() => this.pushTick(), 250)
                  else this.pushTick()
                }
              }

              if (!this.remote) {
                if (state === window.YT.PlayerState.PLAYING) {
                  this.pushEvent("playback", {playing: true})
                } else if (state === window.YT.PlayerState.PAUSED && this.hasPlayed) {
                  // A blocked autoplay can report PAUSED before anything ever
                  // played: only a real pause should pause the room.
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
                const body = new URLSearchParams({
                  ...payload,
                  token: this.el.dataset.presenceToken,
                  _csrf_token: this.csrfToken()
                })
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
              if (playing) {
                this.playWithFade()
              } else {
                this.resetRate()
                this.pauseWithFade()
                this.hideAutoplayPrompt()
              }
              setTimeout(() => { this.remote = false }, 800)
            },

            // Fades the soundtrack in when a song starts (or a listener
            // enters the room) and out before pausing, so playback never
            // starts or stops with a hard cut.
            playWithFade() {
              if (!this.player || !this.player.setVolume) {
                this.player.playVideo()
                return
              }

              const state = this.player.getPlayerState()
              // `hasPlayed` keeps a fresh tune-in (or a brand new song) fading
              // in even if a seek already put the player in BUFFERING.
              const alreadyPlaying =
                this.hasPlayed &&
                (state === window.YT.PlayerState.PLAYING ||
                  state === window.YT.PlayerState.BUFFERING)

              if (!alreadyPlaying) this.player.setVolume(0)
              this.player.playVideo()
              this.fadeTo(this.targetVolume, 600)
            },

            pauseWithFade() {
              if (!this.player || !this.player.setVolume) {
                this.player.pauseVideo()
                return
              }

              const state = this.player.getPlayerState()
              if (state !== window.YT.PlayerState.PLAYING && state !== window.YT.PlayerState.BUFFERING) {
                this.player.pauseVideo()
                return
              }

              this.targetVolume = this.player.getVolume() || 100
              this.fadeTo(0, 400, () => {
                if (this.player && this.player.pauseVideo) this.player.pauseVideo()
              })
            },

            fadeTo(target, duration = 500, done) {
              if (!this.player || !this.player.setVolume) {
                if (done) done()
                return
              }

              if (this.fadeTimer) clearInterval(this.fadeTimer)
              this.pendingFadeDone = done || null

              const start = this.player.getVolume()
              const startedAt = Date.now()

              this.fadeTimer = setInterval(() => {
                const t = Math.min((Date.now() - startedAt) / duration, 1)
                // Smooth ease-in-out instead of a linear ramp.
                const eased = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2
                this.player.setVolume(Math.round(start + (target - start) * eased))

                if (t >= 1) {
                  clearInterval(this.fadeTimer)
                  this.fadeTimer = null
                  const finished = this.pendingFadeDone
                  this.pendingFadeDone = null
                  if (finished) finished()
                }
              }, 30)
            },

            // Hard seek used by the Sync button: both the timestamp and the
            // play/pause state are forced from the room's canonical position.
            seekTo(position, playing) {
              this.remote = true
              this.resetRate()
              this.player.seekTo(position, true)
              setTimeout(() => { this.remote = false }, 800)

              if (playing) {
                this.requestPlay()
              } else {
                this.player.pauseVideo()
                this.hideAutoplayPrompt()
              }
            },

            // Plays the video; if the browser blocked autoplay, shows the
            // click-to-play prompt and arms a retry on the next gesture.
            requestPlay() {
              this.applyState(true)
              clearTimeout(this.autoplayCheck)
              this.autoplayCheck = setTimeout(() => {
                if (!this.player || !this.ready) return
                const state = this.player.getPlayerState()
                const blocked =
                  state !== window.YT.PlayerState.PLAYING &&
                  state !== window.YT.PlayerState.BUFFERING
                this.waitingForGesture = blocked
                if (blocked) this.showAutoplayPrompt()
                else this.hideAutoplayPrompt()
              }, 2000)
            },

            applyPlayback(playing) {
              if (playing) this.requestPlay()
              else this.applyState(false)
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

            // Browsers refuse to play audio before the visitor interacts with
            // the page. The prompt turns that blocked autoplay into one clear
            // click, and the click jumps to where the room is by then.
            setupAutoplay() {
              this.autoplayPrompt = this.el.querySelector("#autoplay-prompt")
              this.positionBase = parseInt(this.el.dataset.position || "0", 10) || 0
              this.playingSince =
                this.songId && this.pendingPlaying ? Date.now() : null

              this.onAutoplayClick = () => this.unlockAutoplay()
              if (this.autoplayPrompt) {
                this.autoplayPrompt.addEventListener("click", this.onAutoplayClick)
              }
            },

            showAutoplayPrompt() {
              if (!this.autoplayPrompt) return
              this.autoplayPrompt.classList.remove("hidden")
            },

            hideAutoplayPrompt() {
              if (!this.autoplayPrompt) return
              this.autoplayPrompt.classList.add("hidden")
            },

            unlockAutoplay() {
              this.hideAutoplayPrompt()
              this.waitingForGesture = false
              if (!this.player || !this.ready || !this.pendingPlaying) return

              // The room kept playing while we were blocked: seek to the
              // estimated current position instead of starting behind.
              const elapsed =
                this.playingSince == null ? 0 : (Date.now() - this.playingSince) / 1000
              const target = Math.floor(this.positionBase + elapsed)
              if (target > 0) this.player.seekTo(target, true)

              this.applyState(true)
            },

            // Remember the room position a song started at, so a blocked
            // viewer can catch up when it finally gets to play.
            trackPlaying(position, playing) {
              this.positionBase = position || 0
              this.playingSince = playing ? Date.now() : null
            },

            setPlaying(playing) {
              if (playing && this.playingSince == null) {
                this.playingSince = Date.now()
              } else if (!playing && this.playingSince != null) {
                this.positionBase += (Date.now() - this.playingSince) / 1000
                this.playingSince = null
              }
            },

            setSyncPoint(position) {
              this.syncPosition = position
              this.syncAt = Date.now()
            },

            // Pausing freezes the expected position; resuming restarts the clock.
            adjustSyncPoint(playing) {
              if (this.syncPosition == null) return
              const now = Date.now()

              if (playing) {
                this.syncAt = now
              } else {
                this.syncPosition += (now - this.syncAt) / 1000
                this.syncAt = now
              }
            },

            // Only the leader reports its time: it is the reference everyone
            // else follows.
            tick() {
              if (!this.isLeader || !this.pendingPlaying) return
              if (!this.player || !this.ready || !this.songId) return
              if (this.player.getPlayerState() !== window.YT.PlayerState.PLAYING) return

              this.pushTick()
            },

            pushTick() {
              if (!this.songId || !this.player || !this.player.getCurrentTime) return
              if (this.adPlaying()) return

              // Fractional seconds: the server keeps the float so listeners
              // have a precise reference.
              this.pushEvent("playback_tick", {
                song_id: this.songId,
                seconds: this.player.getCurrentTime()
              })
            },

            // Viewers correct themselves against the room's timeline: a small
            // drift is fixed by nudging the playback rate, a large one by
            // seeking. Seeks are audible, rate nudges are not.
            checkDrift() {
              if (this.isLeader || this.syncPosition == null) return
              if (!this.player || !this.ready) return

              if (
                !this.pendingPlaying ||
                this.adPlaying() ||
                this.player.getPlayerState() !== window.YT.PlayerState.PLAYING
              ) {
                this.resetRate()
                return
              }

              const expected = this.projectedPosition()
              const drift = this.player.getCurrentTime() - expected
              const distance = Math.abs(drift)

              if (distance > 0.5) {
                this.resetRate()
                this.player.seekTo(expected, true)
              } else if (distance > 0.15) {
                // Too far ahead: play 2% slower. Behind: 2% faster.
                this.setRate(drift > 0 ? 0.98 : 1.02)
              } else {
                this.resetRate()
              }
            },

            // Where the song should be right now, projected from the last
            // reference point (the same math works for every client because
            // it only uses local elapsed time).
            projectedPosition() {
              return Math.max(this.syncPosition + (Date.now() - this.syncAt) / 1000, 0)
            },

            // First play after a load: join the room's timeline instead of
            // whatever moment this client finished buffering.
            alignToSyncPoint() {
              if (this.syncPosition == null) return
              if (!this.player || !this.player.getCurrentTime) return
              if (this.adPlaying()) return

              const expected = this.projectedPosition()
              if (Math.abs(this.player.getCurrentTime() - expected) > 0.25) {
                this.player.seekTo(expected, true)
              }
            },

            setRate(rate) {
              if (this.playbackRate === rate) return
              if (!this.player || !this.player.setPlaybackRate) return
              this.playbackRate = rate
              this.player.setPlaybackRate(rate)
            },

            resetRate() {
              this.setRate(1)
            },

            // Ads run in the same player: their clock would poison the room's
            // sync reference. The song's duration is the anchor: a much
            // shorter clip means an ad is playing.
            trackDuration() {
              if (!this.player || !this.player.getDuration) return
              const duration = this.player.getDuration()
              if (!duration) return

              if (this.songDuration == null || duration > this.songDuration + 2) {
                this.songDuration = duration
              }
            },

            adPlaying() {
              if (this.songDuration == null) return false
              if (!this.player || !this.player.getDuration) return false
              const duration = this.player.getDuration()
              return duration > 0 && duration < this.songDuration - 2
            },

            // Blinds are a per-viewer preference: the slats cover the video
            // while the iframe keeps playing underneath. The state lives in
            // localStorage, never on the server.
            setupBlinds() {
              this.blindsOverlay = this.el.querySelector("#blinds-overlay")
              this.blindsButton = this.el.querySelector("#blinds-toggle")
              this.blindsSlats = Array.from(this.el.querySelectorAll(".blinds-slat"))
              this.blindsIconOpen = this.el.querySelector("[data-blinds-icon='open']")
              this.blindsIconClose = this.el.querySelector("[data-blinds-icon='close']")

              let stored = null
              try { stored = localStorage.getItem("beamjam:blinds") } catch (_error) {}
              this.applyBlinds(stored === "closed")

              this.onBlindsClick = () => this.applyBlinds(!this.blindsClosed)
              this.blindsButton.addEventListener("click", this.onBlindsClick)
            },

            applyBlinds(closed) {
              this.blindsClosed = closed

              this.blindsSlats.forEach((slat) => {
                slat.classList.toggle("scale-y-100", closed)
                slat.classList.toggle("scale-y-0", !closed)
              })

              // While closed the overlay swallows clicks, so the covered
              // player cannot be interacted with through the slats.
              this.blindsOverlay.classList.toggle("pointer-events-auto", closed)
              this.blindsOverlay.classList.toggle("pointer-events-none", !closed)

              const label = closed ? "Open blinds" : "Close blinds"
              this.blindsButton.setAttribute("aria-pressed", String(closed))
              this.blindsButton.setAttribute("aria-label", label)
              this.blindsButton.setAttribute("title", label)
              this.blindsIconOpen.classList.toggle("hidden", !closed)
              this.blindsIconClose.classList.toggle("hidden", closed)

              try {
                localStorage.setItem("beamjam:blinds", closed ? "closed" : "open")
              } catch (_error) {}
            },

            destroyed() {
              // Leaving the room: beacon so the server can decide whether
              // this was the last listener before storing the position.
              this.savePosition({beacon: true})
              clearInterval(this.saveTimer)
              clearInterval(this.tickTimer)
              clearInterval(this.syncTimer)
              clearInterval(this.fadeTimer)
              clearTimeout(this.autoplayCheck)
              window.removeEventListener("keydown", this.onKeydown)
              document.removeEventListener("click", this.onGesture)
              document.removeEventListener("visibilitychange", this.saveOnHide)
              window.removeEventListener("pagehide", this.saveOnPageHide)
              if (this.blindsButton) {
                this.blindsButton.removeEventListener("click", this.onBlindsClick)
              }
              if (this.autoplayPrompt) {
                this.autoplayPrompt.removeEventListener("click", this.onAutoplayClick)
              }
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
            disabled={@playlist_empty || not @can_queue}
            aria-pressed={to_string(@room.shuffle)}
            title="Shuffle the next song"
            class={control_class(@room.shuffle)}
          >
            <.icon name="hero-arrows-right-left" class="size-4" /> Shuffle
          </button>

          <button
            id="loop-button"
            type="button"
            phx-click="toggle_loop"
            disabled={@playlist_empty || not @can_queue}
            aria-pressed={to_string(@room.loop_song)}
            title="Repeat the current song"
            class={control_class(@room.loop_song)}
          >
            <.icon name="hero-arrow-path" class="size-4" /> Repeat
          </button>

          <button
            id="previous-button"
            type="button"
            phx-click="previous"
            disabled={@playlist_empty || not @can_queue}
            aria-label="Previous"
            title="Play the previous song (⌘/Ctrl + ←)"
            class={control_class(false)}
          >
            <.icon name="hero-backward" class="size-4" />
          </button>

          <button
            id="play-pause-button"
            type="button"
            phx-click="toggle_playback"
            disabled={@playlist_empty || not @can_queue}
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
            disabled={@playlist_empty || not @can_queue}
            aria-label="Next"
            title="Play the next song (⌘/Ctrl + →)"
            class={control_class(false)}
          >
            <.icon name="hero-forward" class="size-4" />
          </button>

          <button
            id="discover-button"
            type="button"
            phx-click="toggle_discover"
            disabled={@playlist_empty || not @can_queue}
            aria-pressed={to_string(@room.discover)}
            title="Keep playing similar songs when the queue runs out"
            class={control_class(@room.discover)}
          >
            <.icon name="hero-sparkles" class="size-4" /> Discover
          </button>

          <div class="group relative inline-flex">
            <button
              id="discover-info"
              type="button"
              aria-label="About Discover"
              aria-describedby="discover-info-text"
              class="inline-flex items-center justify-center rounded-full p-1 text-zinc-500 transition hover:text-zinc-300 focus:outline-none"
            >
              <.icon name="hero-information-circle" class="size-5" />
            </button>
            <p
              id="discover-info-text"
              role="tooltip"
              class="pointer-events-none absolute bottom-full left-1/2 z-20 mb-2 w-64 -translate-x-1/2 rounded-lg bg-zinc-900 p-2 text-xs leading-relaxed text-white opacity-0 shadow-lg transition group-hover:opacity-100 group-focus-within:opacity-100 dark:bg-zinc-100 dark:text-zinc-900"
            >
              {discover_info(@room)}
            </p>
          </div>
        </div>

        <div
          :if={@is_host}
          id="host-settings"
          class="mt-3 flex shrink-0 flex-wrap items-center gap-2 rounded-lg border border-dashed border-zinc-300 p-2 dark:border-zinc-700"
        >
          <span class="text-xs font-semibold uppercase tracking-wide text-zinc-500">
            Host settings
          </span>
          <button
            id="dj-mode-button"
            type="button"
            phx-click="toggle_dj_mode"
            aria-pressed={to_string(@room.dj_mode)}
            title="Only the host can change the queue and add songs"
            class={control_class(@room.dj_mode)}
          >
            <.icon name="hero-musical-note" class="size-4" /> DJ mode
          </button>

          <button
            id="sync-button"
            type="button"
            phx-click="sync_players"
            disabled={@playlist_empty}
            title="Jump everyone to the same timestamp"
            class={control_class(false)}
          >
            <.icon name="hero-arrow-path-rounded-square" class="size-4" /> Sync
          </button>
        </div>
      </div>
    </section>
    """
  end

  defp discover_info(%{discover: true}) do
    "Discover is on: when the queue runs out, similar songs keep playing, based on the artists and genres in your queue. They are not added to the queue."
  end

  defp discover_info(_room) do
    "Discover is off: when the queue runs out, it loops back to the start of the queue."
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
end
