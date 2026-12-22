defmodule BeamjamWeb.RoomLive.Show.Queue do
  @moduledoc """
  The room queue: play, remove and (for the host or non-DJ rooms) reorder songs.
  """
  use BeamjamWeb, :html

  attr :room, Beamjam.Rooms.Room, required: true
  attr :current_song, :any, default: nil
  attr :is_host, :boolean, required: true
  attr :can_queue, :boolean, required: true
  attr :queue, :any, required: true

  def queue(assigns) do
    ~H"""
    <section id="queue-panel" class="rounded-xl bg-slate-100 p-4 dark:bg-slate-800 lg:col-span-2">
      <div class="mb-3 flex items-center justify-between gap-3">
        <h2 class="text-lg font-semibold">Queue</h2>
        <div class="flex items-center gap-2">
          <span
            :if={@room.dj_mode && @is_host}
            id="dj-mode-badge"
            class="inline-flex items-center gap-1.5 rounded-full bg-amber-500/15 px-2.5 py-1 text-xs font-medium text-amber-600 dark:text-amber-400"
          >
            <.icon name="hero-musical-note" class="size-3.5" /> DJ mode
          </span>
          <span
            :if={@room.discover}
            id="discover-badge"
            class="inline-flex items-center gap-1.5 rounded-full bg-brand/15 px-2.5 py-1 text-xs font-medium text-brand"
          >
            <.icon name="hero-sparkles" class="size-3.5" /> Discover mode
          </span>
        </div>
      </div>

      <ol
        id="queue"
        phx-update="stream"
        phx-hook="SortableQueue"
        data-current-id={@current_song && @current_song.id}
        data-sortable={to_string(@can_queue)}
        class="max-h-96 divide-y divide-zinc-200 overflow-y-auto [counter-reset:queue] dark:divide-zinc-800"
      >
        <li id="queue-empty" class="hidden py-2 text-sm text-zinc-500 only:block">
          No songs queued yet.
        </li>
        <li
          :for={{dom_id, song} <- @queue}
          id={dom_id}
          data-song-id={song.id}
          data-current={song.id == (@current_song && @current_song.id)}
          class="flex items-center gap-3 py-2 text-sm"
        >
          <%!-- CSS counter numbers the stream items 1..N, regardless of stored position --%>
          <span class="w-6 shrink-0 text-right text-xs text-zinc-500 [counter-increment:queue] before:content-[counter(queue)]"></span>

          <%!-- The active highlight wraps the song, not the number. --%>
          <div class={[
            "flex min-w-0 flex-1 items-center gap-3 rounded-lg transition",
            song.id == (@current_song && @current_song.id) &&
              "bg-brand/10 px-2 ring-1 ring-brand/30 ring-inset"
          ]}>
            <button
              :if={@can_queue}
              type="button"
              class="drag-handle shrink-0 cursor-grab text-zinc-500 transition hover:text-zinc-300 active:cursor-grabbing"
              aria-label="Drag to reorder"
            >
              <.icon name="hero-bars-3" class="size-4" />
            </button>
            <button
              type="button"
              id={"play-song-#{song.id}"}
              phx-click="play_song"
              phx-value-song_id={song.id}
              disabled={not @can_queue}
              title={if @can_queue, do: "Play this song"}
              class="min-w-0 flex-1 truncate text-left transition hover:text-brand disabled:cursor-default disabled:hover:text-inherit"
            >
              {song.title}
            </button>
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
              :if={@can_queue}
              type="button"
              id={"remove-song-#{song.id}"}
              phx-click="remove_song"
              phx-value-song_id={song.id}
              aria-label="Remove song"
              title="Remove from queue"
              class="inline-flex shrink-0 items-center justify-center rounded-lg p-1 text-zinc-500 transition hover:bg-zinc-200 hover:text-zinc-700 dark:hover:bg-zinc-700 dark:hover:text-zinc-200"
            >
              <.icon name="hero-x-mark" class="cursor-pointer" />
            </button>
          </div>
        </li>
      </ol>
    </section>
    """
  end
end
