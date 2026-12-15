defmodule BeamjamWeb.RoomLive.Show.Search do
  @moduledoc """
  The YouTube search panel, plus the locked notice shown to visitors while the
  host is in DJ mode.
  """
  use BeamjamWeb, :html

  attr :form, :any, required: true
  attr :error, :any, default: nil
  attr :results, :any, required: true
  attr :page, :integer, required: true
  attr :has_next, :boolean, required: true

  def search_panel(assigns) do
    ~H"""
    <section
      id="search-panel"
      class="flex h-[540px] max-h-[70dvh] flex-col overflow-hidden rounded-xl bg-slate-100 p-4 dark:bg-slate-800"
    >
      <h2 class="mb-3 shrink-0 text-lg font-semibold">Search songs</h2>

      <.form
        for={@form}
        id="song-search-form"
        phx-change="search"
        phx-submit="search"
        class="shrink-0"
      >
        <.input
          field={@form[:query]}
          type="search"
          label="Search songs"
          placeholder="Search YouTube..."
          autocomplete="off"
          phx-debounce="500"
        />
      </.form>

      <p :if={@error} id="search-error" class="mt-3 shrink-0 text-sm text-amber-500">
        {@error}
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
          :for={{dom_id, item} <- @results}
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
        :if={@page > 1 || @has_next}
        id="search-pagination"
        class="mt-3 flex shrink-0 items-center gap-3 text-sm"
      >
        <button
          :if={@page > 1}
          id="search-prev"
          phx-click="search_page"
          phx-value-page={@page - 1}
          class="rounded-lg border border-zinc-300 px-3 py-1.5 text-xs transition hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
        >
          Previous
        </button>
        <span class="text-xs text-zinc-500">Page {@page}</span>
        <button
          :if={@has_next}
          id="search-next"
          phx-click="search_page"
          phx-value-page={@page + 1}
          class="rounded-lg border border-zinc-300 px-3 py-1.5 text-xs transition hover:border-zinc-400 hover:bg-zinc-200 dark:border-zinc-600 dark:hover:border-zinc-400 dark:hover:bg-zinc-700"
        >
          Next
        </button>
      </nav>
    </section>
    """
  end

  def locked_panel(assigns) do
    ~H"""
    <section
      id="search-panel-locked"
      class="flex h-[540px] max-h-[70dvh] flex-col items-center justify-center overflow-hidden rounded-xl bg-slate-100 p-4 text-center dark:bg-slate-800"
    >
      <.icon name="hero-lock-closed" class="size-8 text-zinc-400" />
      <h2 class="mt-3 text-lg font-semibold">DJ mode is on</h2>
      <p class="mt-1 max-w-xs text-sm text-zinc-500">
        Only the host can add songs and change the queue right now.
      </p>
    </section>
    """
  end
end
