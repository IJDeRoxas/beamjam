defmodule BeamjamWeb.RoomLive.Show do
  use BeamjamWeb, :live_view

  alias Beamjam.Repo
  alias Beamjam.Rooms
  alias Beamjam.YouTube
  alias BeamjamWeb.Presence
  alias BeamjamWeb.RoomLive.Show.{Player, Queue, Search, ShareModal}

  @per_page 10

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {@room.name}
        <:subtitle>
          Hosted by {@room.user.email}
          <span
            id="listener-count"
            class="ml-2 inline-flex items-center gap-1 rounded-full bg-brand/15 px-2 py-0.5 align-middle text-xs font-medium"
          >
            <.icon name="hero-users" class="size-3.5" />
            {@listener_count} {if @listener_count == 1, do: "listener", else: "listeners"}
          </span>
        </:subtitle>
        <:actions>
          <.button id="share-room-button" phx-click="show_share">
            <.icon name="hero-share" /> Share
          </.button>
          <.button navigate={~p"/rooms"}>
            <.icon name="hero-arrow-left" />
          </.button>
          <.button
            :if={@is_host}
            variant="primary"
            navigate={~p"/rooms/#{@room.slug}/edit"}
          >
            <.icon name="hero-pencil-square" /> Edit room
          </.button>
        </:actions>
      </.header>

      <%!-- Keep the modal in a stable slot: inserting a keyed sibling before
      #room-shortcuts makes morphdom move the player container, which reloads
      the YouTube iframe and resets playback to 0. --%>
      <div id="share-modal-slot">
        <ShareModal.share_modal :if={@show_share} share_url={@share_url} />
      </div>

      <div id="room-shortcuts" phx-hook=".RoomShortcuts" class="mt-6 grid gap-6 lg:grid-cols-2">
        <Player.player
          room={@room}
          current_song={@current_song}
          position={@current_position || 0}
          playlist_empty={@playlist_empty}
          is_host={@is_host}
          can_queue={can_queue?(@room, @is_host)}
          presence_token={@presence_token}
        />

        <Search.search_panel
          :if={can_queue?(@room, @is_host)}
          form={@search_form}
          error={@search_error}
          results={@streams.search_results}
          page={@search_page}
          has_next={@search_has_next}
        />
        <Search.locked_panel :if={not can_queue?(@room, @is_host)} />

        <Queue.queue
          room={@room}
          current_song={@current_song}
          is_host={@is_host}
          can_queue={can_queue?(@room, @is_host)}
          queue={@streams.queue}
        />
      </div>

      <%!-- Spotify-style shortcuts: Cmd/Ctrl + Right/Left play the next/previous song. --%>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".RoomShortcuts">
        export default {
          mounted() {
            this.onKeydown = (event) => {
              const modifier = event.metaKey || event.ctrlKey
              const target = event.target
              const typing =
                target instanceof HTMLElement &&
                (target.isContentEditable ||
                  ["INPUT", "TEXTAREA", "SELECT"].includes(target.tagName))

              if (!modifier || typing) return

              if (event.key === "ArrowRight") {
                event.preventDefault()
                this.pushEvent("next", {})
              } else if (event.key === "ArrowLeft") {
                event.preventDefault()
                this.pushEvent("previous", {})
              }
            }

            window.addEventListener("keydown", this.onKeydown)

            // Media keys from headphones/earbuds (Bluetooth next/previous).
            if ("mediaSession" in navigator) {
              navigator.mediaSession.setActionHandler("nexttrack", () =>
                this.pushEvent("next", {})
              )
              navigator.mediaSession.setActionHandler("previoustrack", () =>
                this.pushEvent("previous", {})
              )
            }
          },
          destroyed() {
            window.removeEventListener("keydown", this.onKeydown)

            if ("mediaSession" in navigator) {
              navigator.mediaSession.setActionHandler("nexttrack", null)
              navigator.mediaSession.setActionHandler("previoustrack", null)
            }
          }
        }
      </script>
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
    presence_token = presence_token()
    share_url = BeamjamWeb.Endpoint.url() <> ~p"/rooms/#{room.slug}"

    is_host =
      case socket.assigns.current_scope do
        %{user: %{id: user_id}} -> user_id == room.user_id
        _ -> false
      end

    presences =
      if connected?(socket) do
        Rooms.subscribe_room(room)
        subscribe_presence(room, presence_token, socket)
      else
        %{}
      end

    socket =
      socket
      |> assign(:page_title, room.name)
      |> assign(:presence_token, presence_token)
      |> assign(:listener_count, map_size(presences))
      |> assign(:is_leader, leader?(presences, presence_token))
      |> assign(:is_host, is_host)
      |> assign(:room, room)
      |> assign(:share_url, share_url)
      |> assign(:og_url, share_url)
      |> assign(:og_title, room.name)
      |> assign(:og_description, room_meta_description(room, current_song))
      |> assign(:og_image, current_song && current_song.thumbnail_url)
      |> assign(:og_image_alt, room_meta_image_alt(room, current_song))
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
      |> assign(:current_position, current_song && Rooms.playback_position(room, current_song))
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
    if can_queue?(socket) do
      attrs = Map.take(params, ["youtube_id", "title", "thumbnail_url"])

      case Rooms.add_song(socket.assigns.room, attrs) do
        {:ok, _song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, refresh_room(socket)}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Could not add that song to the queue.")}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("next", _params, socket) do
    if can_queue?(socket), do: play_next(socket), else: deny_queue_change(socket)
  end

  def handle_event("previous", _params, socket) do
    if can_queue?(socket) do
      case Rooms.previous_song(socket.assigns.room) do
        {:ok, _song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, refresh_room(socket)}

        {:error, _reason} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("song_ended", %{"song_id" => song_id}, socket) do
    current = socket.assigns.current_song

    if current && to_string(current.id) == to_string(song_id) do
      case Rooms.advance_queue(socket.assigns.room, song_id) do
        {:ok, song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)

          # A one-song queue loops back to the same song: force the player to
          # reload it, otherwise no `player:load` event is pushed and the ended
          # video never restarts.
          socket =
            if to_string(song.id) == to_string(song_id) do
              assign(socket, :player_song_id, nil)
            else
              socket
            end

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
    if can_queue?(socket) do
      case Rooms.toggle_playback(socket.assigns.room) do
        {:ok, room, song} ->
          if song_changed?(socket, song) do
            Rooms.broadcast_room(room, :queue_updated)
            Rooms.broadcast_room(room, :playback)
            {:noreply, refresh_room(socket)}
          else
            Rooms.broadcast_room(room, :playback)

            {:noreply,
             assign(socket, :room, %{socket.assigns.room | is_playing: room.is_playing})}
          end

        {:error, :empty_queue} ->
          {:noreply, socket}
      end
    else
      reassert_playback(socket)
    end
  end

  def handle_event("toggle_shuffle", _params, socket) do
    if can_queue?(socket) do
      case Rooms.set_shuffle(socket.assigns.room, not socket.assigns.room.shuffle) do
        {:ok, room} ->
          Rooms.broadcast_room(room, :settings)
          {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}

        {:error, _changeset} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("toggle_discover", _params, socket) do
    if can_queue?(socket) do
      case Rooms.set_discover(socket.assigns.room, not socket.assigns.room.discover) do
        {:ok, room} ->
          Rooms.broadcast_room(room, :settings)
          {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}

        {:error, _changeset} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("toggle_loop", _params, socket) do
    if can_queue?(socket) do
      case Rooms.set_loop_song(socket.assigns.room, not socket.assigns.room.loop_song) do
        {:ok, room} ->
          Rooms.broadcast_room(room, :settings)
          {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}

        {:error, _changeset} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("toggle_dj_mode", _params, socket) do
    if socket.assigns.is_host do
      case Rooms.set_dj_mode(socket.assigns.room, not socket.assigns.room.dj_mode) do
        {:ok, room} ->
          Rooms.broadcast_room(room, :settings)
          {:noreply, refresh_room(socket)}

        {:error, _changeset} ->
          {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("play_song", %{"song_id" => song_id}, socket) do
    if can_queue?(socket) do
      case Rooms.start_song(socket.assigns.room, song_id) do
        {:ok, _song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)

          {:noreply,
           socket
           |> refresh_room()
           |> push_event("player:apply", %{playing: true})}

        {:error, _reason} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("remove_song", %{"song_id" => song_id}, socket) do
    if can_queue?(socket) do
      case Rooms.remove_song(socket.assigns.room, song_id) do
        {:ok, _song} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, refresh_room(socket)}

        {:error, :not_found} ->
          {:noreply, socket}
      end
    else
      deny_queue_change(socket)
    end
  end

  def handle_event("reorder_queue", %{"song_ids" => song_ids}, socket) do
    if can_queue?(socket) do
      case Rooms.reorder_queue(socket.assigns.room, song_ids) do
        {:ok, _} ->
          Rooms.broadcast_room(socket.assigns.room, :queue_updated)
          {:noreply, socket}

        {:error, :stale_queue} ->
          # The queue changed elsewhere while dragging: resync with the server.
          {:noreply, refresh_room(socket)}
      end
    else
      deny_queue_change(socket)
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
    # Only the leader persists the position: a lagging viewer would otherwise
    # overwrite it with its own, behind, timestamp.
    if socket.assigns.is_leader do
      _ = Rooms.save_song_position(socket.assigns.room, song_id, trunc(seconds))
    end

    {:noreply, socket}
  end

  def handle_event("playback_tick", %{"song_id" => song_id, "seconds" => seconds}, socket)
      when is_number(seconds) do
    current = socket.assigns.current_song

    if socket.assigns.is_leader && current && to_string(current.id) == to_string(song_id) do
      # Keep the fractional seconds: listeners use this as the sync reference.
      Rooms.broadcast_playback_tick(socket.assigns.room, current.id, seconds)
    end

    {:noreply, socket}
  end

  # Manual resync from the host settings: jump every listener to the room's
  # canonical timestamp. The position is projected from the last saved one,
  # so it stays accurate while the room is playing, and is persisted again to
  # anchor later joins.
  def handle_event("sync_players", _params, socket) do
    with true <- socket.assigns.is_host,
         %{} = song <- socket.assigns.current_song do
      position = Rooms.playback_position(socket.assigns.room, song)
      _ = Rooms.save_song_position(socket.assigns.room, song.id, trunc(position))

      Rooms.broadcast_playback_resync(
        socket.assigns.room,
        song.id,
        position,
        socket.assigns.room.is_playing
      )
    end

    {:noreply, socket}
  end

  def handle_event("playback", %{"playing" => playing}, socket) do
    if can_queue?(socket) do
      case Rooms.set_playing(socket.assigns.room, playing) do
        {:ok, room} ->
          Rooms.broadcast_room(room, :playback)
          {:noreply, assign(socket, :room, %{socket.assigns.room | is_playing: room.is_playing})}

        {:error, _changeset} ->
          {:noreply, socket}
      end
    else
      reassert_playback(socket)
    end
  end

  def handle_event("listener_sync", _params, socket) do
    {:noreply, push_listeners(socket)}
  end

  @impl true
  def handle_info({:playback_tick, song_id, seconds}, socket) do
    current = socket.assigns.current_song

    socket =
      if current && to_string(current.id) == to_string(song_id) do
        push_event(socket, "player:sync", %{
          song_id: current.id,
          position: seconds,
          playing: socket.assigns.room.is_playing
        })
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_info({:playback_resync, song_id, seconds, playing}, socket) do
    current = socket.assigns.current_song

    socket =
      if current && to_string(current.id) == to_string(song_id) do
        push_event(socket, "player:resync", %{
          song_id: current.id,
          position: seconds,
          playing: playing
        })
      else
        socket
      end

    {:noreply, socket}
  end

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
    # The queue items render host-only controls, and streams do not re-render
    # on assign changes: re-stream the queue when DJ mode flips.
    if socket.assigns.room.dj_mode != room.dj_mode do
      {:noreply, refresh_room(socket)}
    else
      {:noreply, assign(socket, :room, merge_settings(socket.assigns.room, room))}
    end
  end

  def handle_info(:room_deleted, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "This room was deleted.")
     |> push_navigate(to: ~p"/rooms")}
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff", topic: topic}, socket) do
    if topic == Presence.room_topic(socket.assigns.room.id) do
      {:noreply, push_listeners(socket)}
    else
      {:noreply, socket}
    end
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

  # Link preview copy (Slack, Discord, iMessage...) for shared room links.
  defp room_meta_description(room, %{title: title}) do
    "Now playing \"#{title}\" in #{room.name} on Beamjam. Join the room and listen together."
  end

  defp room_meta_description(room, _current_song) do
    "Join #{room.name} on Beamjam and listen together: queue YouTube tracks and keep everyone on the same beat."
  end

  defp room_meta_image_alt(room, %{title: title}), do: "#{title} · #{room.name} on Beamjam"
  defp room_meta_image_alt(_room, _current_song), do: "Beamjam: shared listening rooms"

  defp merge_settings(current, updated) do
    %{
      current
      | shuffle: updated.shuffle,
        discover: updated.discover,
        loop_song: updated.loop_song,
        dj_mode: updated.dj_mode
    }
  end

  defp can_queue?(socket), do: can_queue?(socket.assigns.room, socket.assigns.is_host)

  defp can_queue?(room, is_host), do: not room.dj_mode or is_host

  defp deny_queue_change(socket) do
    {:noreply, put_flash(socket, :error, "DJ mode is on: only the host can change the queue.")}
  end

  # Tells the client to go back to the room's playback state after a rejected
  # play/pause attempt.
  defp reassert_playback(socket) do
    {:noreply, push_event(socket, "player:apply", %{playing: socket.assigns.room.is_playing})}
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
    |> assign(:current_position, current_song && Rooms.playback_position(room, current_song))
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
        position: Rooms.playback_position(socket.assigns.room, song),
        playing: socket.assigns.room.is_playing
      })
    end
  end

  # A random token identifies this viewer in the room presence, and is also
  # sent with the unload beacon so the server can tell whether the sender was
  # the last listener.
  defp presence_token do
    :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
  end

  defp subscribe_presence(room, token, socket) do
    topic = Presence.room_topic(room.id)
    Phoenix.PubSub.subscribe(Beamjam.PubSub, topic)

    # Nobody was watching: the previous discover session is over, so its songs
    # can be played again.
    if map_size(Presence.list(topic)) == 0 do
      Rooms.end_discover_session(room)
    end

    user = socket.assigns.current_scope && socket.assigns.current_scope.user

    {:ok, _} =
      Presence.track(self(), topic, token, %{
        # Monotonic, so two viewers joining in the same millisecond still
        # have a strict order: the first one stays the leader.
        joined_at: System.unique_integer([:monotonic, :positive]),
        email: user && user.email
      })

    Presence.list(topic)
  end

  defp push_listeners(socket) do
    presences = Presence.list(Presence.room_topic(socket.assigns.room.id))
    leader = leader?(presences, socket.assigns.presence_token)

    socket
    |> assign(:listener_count, map_size(presences))
    |> assign(:is_leader, leader)
    |> push_event("listeners", %{
      count: map_size(presences),
      leader: leader
    })
  end

  # The leader is the listener that joined first; only it persists the
  # playback position periodically.
  defp leader?(presences, token) do
    presences
    |> Enum.flat_map(fn {key, %{metas: metas}} ->
      Enum.map(metas, &{Map.get(&1, :joined_at, 0), key})
    end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> case do
      {_joined_at, leader} -> leader == token
      nil -> true
    end
  end
end
