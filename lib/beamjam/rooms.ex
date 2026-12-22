defmodule Beamjam.Rooms do
  @moduledoc """
  The Rooms context: rooms, their queues and playback state.
  """

  import Ecto.Query, warn: false

  alias Beamjam.Accounts.Scope
  alias Beamjam.Discovery
  alias Beamjam.Repo
  alias Beamjam.Rooms.{Room, RoomSong}
  alias Beamjam.YouTube

  ## Rooms

  @doc """
  Returns a Flop-paginated list of rooms owned by the user in the given scope.

  Accepts Flop parameters (page, page_size, order_by, filters, ...) as a map
  with string keys, e.g. straight from URL query params.
  """
  def list_rooms(%Scope{} = scope, params \\ %{}) do
    Room
    |> where([r], r.user_id == ^scope.user.id)
    |> Flop.validate_and_run!(params, for: Room, repo: Repo, replace_invalid_params: true)
  end

  @doc """
  Gets a room by slug, raising if it does not exist.
  """
  def get_room_by_slug!(slug) do
    Repo.get_by!(Room, slug: slug)
  end

  @doc """
  Gets a room by slug, or nil if it does not exist.
  """
  def get_room_by_slug(slug) do
    Repo.get_by(Room, slug: slug)
  end

  @doc """
  Gets a room by slug for the given user scope, raising if it does not exist
  or belongs to another user.
  """
  def get_user_room!(%Scope{} = scope, slug) do
    Repo.get_by!(Room, slug: slug, user_id: scope.user.id)
  end

  @doc """
  Creates a room owned by the user in the given scope.

  The slug is derived from the name and made unique.
  """
  def create_room(%Scope{} = scope, attrs) do
    %Room{user_id: scope.user.id}
    |> Room.changeset(attrs)
    |> put_unique_slug(nil)
    |> Repo.insert()
  end

  @doc """
  Updates a room owned by the user in the given scope.

  The slug is regenerated when the name changes.
  """
  def update_room(%Scope{} = scope, %Room{} = room, attrs) do
    true = room.user_id == scope.user.id

    room
    |> Room.changeset(attrs)
    |> put_unique_slug(room.id)
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking room changes.
  """
  def change_room(%Room{} = room, attrs \\ %{}) do
    Room.changeset(room, attrs)
  end

  @doc """
  Deletes a room and notifies anyone listening in it.
  """
  def delete_room(%Scope{} = scope, %Room{} = room) do
    true = room.user_id == scope.user.id

    with {:ok, room} <- Repo.delete(room) do
      Phoenix.PubSub.broadcast(Beamjam.PubSub, room_topic(room), :room_deleted)
      {:ok, room}
    end
  end

  defp put_unique_slug(changeset, room_id) do
    if changeset.changes[:name] do
      name = Ecto.Changeset.get_field(changeset, :name)
      Ecto.Changeset.put_change(changeset, :slug, unique_slug(name, room_id))
    else
      changeset
    end
  end

  defp unique_slug(name, room_id) do
    base = slugify(name)
    find_unique_slug(base, room_id, 1)
  end

  defp find_unique_slug(base, room_id, attempt) do
    candidate = if attempt == 1, do: base, else: "#{base}-#{attempt}"

    query = from(r in Room, where: r.slug == ^candidate)
    query = if room_id, do: where(query, [r], r.id != ^room_id), else: query

    if Repo.exists?(query) do
      find_unique_slug(base, room_id, attempt + 1)
    else
      candidate
    end
  end

  @doc false
  def slugify(name) do
    slug =
      name
      |> to_string()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")

    if slug == "", do: "room", else: slug
  end

  ## Playlist

  @doc """
  Returns the room's playlist: every song in the room, in queue order.

  Songs picked by Discover are hidden: they play, but are never part of the
  queue.
  """
  def list_playlist(%Room{} = room) do
    from(s in RoomSong,
      where: s.room_id == ^room.id and not s.discovered,
      order_by: [asc: s.position, asc: s.id]
    )
    |> Repo.all()
  end

  @doc """
  Returns the song currently playing in the room, if any.
  """
  def current_song(%Room{} = room) do
    case room.current_song_id do
      nil -> nil
      id -> Repo.get(RoomSong, id)
    end
  end

  @doc """
  Appends a song to the room's playlist.

  The song becomes the current one when nothing is pointed at.
  """
  def add_song(%Room{} = room, attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)

    Repo.transaction(fn ->
      room = reload_room(room)

      {:ok, song} =
        %RoomSong{room_id: room.id}
        |> RoomSong.changeset(Map.put(attrs, "position", next_position(room)))
        |> Repo.insert()

      if is_nil(room.current_song_id) do
        {:ok, _room} = update_room(room, current_song_id: song.id)
      end

      song
    end)
  end

  defp next_position(%Room{} = room) do
    from(s in RoomSong,
      where: s.room_id == ^room.id and not s.discovered,
      select: coalesce(max(s.position), 0)
    )
    |> Repo.one()
    |> Kernel.+(1)
  end

  @doc """
  Advances to the next song when the current one ends.

  Optionally takes the id of the song that ended: if it is no longer the
  current song (another viewer already advanced), `{:error, :stale}` is
  returned instead of skipping twice.

  In shuffle mode the next song is a random one that has not played yet in
  this cycle. When the playlist is exhausted, Discover picks a similar song
  (when it is on) or a new cycle starts from the top (or a random song in
  shuffle) so the queue keeps looping. Only when the playlist is empty is the
  current song cleared and the room paused, returning `{:error, :end_of_playlist}`.
  """
  def advance_queue(%Room{} = room, expected_song_id \\ nil) do
    room = reload_room(room)
    current = current_song(room)

    cond do
      current == nil ->
        {:error, :empty_queue}

      expected_song_id && to_string(current.id) != to_string(expected_song_id) ->
        {:error, :stale}

      room.loop_song ->
        replay_song(room, current)

      true ->
        case pop_forward(room, room.forward_history) do
          {song, forward} ->
            play_forward(room, song, forward)

          nil ->
            case pick_next(room, current) do
              nil -> continue_playlist(room, current)
              next -> play_song(room, current, next)
            end
        end
    end
  end

  # Repeat one: the song that ended starts over instead of advancing.
  defp replay_song(%Room{} = room, %RoomSong{} = song) do
    Repo.transaction(fn ->
      {:ok, song} = restart_playback(song)

      {:ok, _room} = update_room(room, current_song_id: song.id)
      song
    end)
  end

  @doc """
  Plays the next song, starting a new cycle (or a Discover song) when the
  playlist is exhausted.
  """
  def next_song(%Room{} = room) do
    room = reload_room(room)

    result =
      case pop_forward(room, room.forward_history) do
        {song, forward} ->
          play_forward(room, song, forward)

        nil ->
          case current_song(room) do
            nil ->
              next_or_discover(room)

            current ->
              case pick_next(room, current) do
                nil -> continue_playlist(room, current)
                next -> play_song(room, current, next)
              end
          end
      end

    with {:ok, song} <- result do
      {:ok, _room} = set_playing(room, true)
      {:ok, song}
    end
  end

  @doc """
  Plays the song that played before the current one again.

  The current song goes back into the upcoming queue, and the previous one
  starts from the beginning. Repeated calls walk further back through the
  history. Returns `{:ok, song}` or `{:error, :no_previous}`.
  """
  def previous_song(%Room{} = room) do
    room = reload_room(room)
    {song, history} = pop_previous(room, room.play_history)
    current = current_song(room)

    case song do
      nil ->
        {:error, :no_previous}

      song ->
        Repo.transaction(fn ->
          if current do
            {:ok, _} = current |> Ecto.Changeset.change(played_at: nil) |> Repo.update()
          end

          {:ok, _} = restart_playback(song)

          {:ok, _room} =
            update_room(room,
              current_song_id: song.id,
              is_playing: true,
              play_history: history,
              forward_history:
                if(current, do: push_forward(room, current.id), else: room.forward_history)
            )

          song
        end)
    end
  end

  # Pops the most recent history entry that still exists in the room. Discover
  # songs are part of the history too: they played, so "previous" must replay
  # them instead of jumping back to the last queued song. Entries whose song was
  # pruned (for example when a Discover session ended) are skipped.
  defp pop_previous(_room, []), do: {nil, []}

  defp pop_previous(%Room{} = room, [song_id | rest]) do
    case Repo.get_by(RoomSong, id: song_id, room_id: room.id) do
      %RoomSong{} = song -> {song, rest}
      nil -> pop_previous(room, rest)
    end
  end

  defp push_history(%Room{} = room, song_id) do
    [song_id | room.play_history]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(50)
  end

  # The mirror of the play history: songs left behind by "previous" so "next"
  # can walk the same list forward again.
  defp pop_forward(_room, []), do: nil

  defp pop_forward(%Room{} = room, [song_id | rest]) do
    case Repo.get_by(RoomSong, id: song_id, room_id: room.id) do
      %RoomSong{} = song -> {song, rest}
      nil -> pop_forward(room, rest)
    end
  end

  defp push_forward(%Room{} = room, song_id) do
    [song_id | room.forward_history]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(50)
  end

  @doc """
  Starts playing a specific song from the room's playlist.

  The song becomes the current one and the room starts playing. A song that
  is not current starts from the beginning; selecting the current song resumes
  it where it left off.
  """
  def start_song(%Room{} = room, song_id) do
    room = reload_room(room)

    with {id, ""} <- Integer.parse(to_string(song_id)),
         %RoomSong{} = song <- Repo.get_by(RoomSong, id: id, room_id: room.id) do
      if room.current_song_id == song.id do
        with {:ok, _room} <- set_playing(room, true), do: {:ok, song}
      else
        Repo.transaction(fn ->
          {:ok, _song} = restart_playback(song)

          {:ok, _room} =
            update_room(room,
              current_song_id: song.id,
              is_playing: true,
              play_history: push_history(room, room.current_song_id),
              forward_history: []
            )

          song
        end)
      end
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Pauses or resumes the room, starting a new cycle when nothing is queued.

  Returns `{:ok, room, song}` with the updated room and the current song.
  """
  def toggle_playback(%Room{} = room) do
    room = reload_room(room)

    result =
      if room.is_playing do
        set_playing(room, false)
      else
        resume(room)
      end

    with {:ok, _room} <- result do
      room = reload_room(room)
      {:ok, room, current_song(room)}
    end
  end

  defp resume(%Room{} = room) do
    case current_song(room) do
      nil ->
        with {:ok, _song} <- next_or_discover(room) do
          set_playing(room, true)
        end

      _song ->
        set_playing(room, true)
    end
  end

  # A Discover song is playing: the queue (if any is left) takes priority.
  defp pick_next(%Room{} = room, %RoomSong{discovered: true}) do
    from(s in RoomSong,
      where: s.room_id == ^room.id and not s.discovered and is_nil(s.played_at),
      order_by: [asc: s.position, asc: s.id],
      limit: 1
    )
    |> Repo.one()
  end

  defp pick_next(%Room{shuffle: true} = room, current) do
    songs =
      from(s in RoomSong,
        where:
          s.room_id == ^room.id and not s.discovered and s.id != ^current.id and
            is_nil(s.played_at)
      )
      |> Repo.all()

    case songs do
      [] -> nil
      songs -> Enum.random(songs)
    end
  end

  defp pick_next(%Room{} = room, current) do
    from(s in RoomSong,
      where:
        s.room_id == ^room.id and not s.discovered and
          (s.position > ^current.position or
             (s.position == ^current.position and s.id > ^current.id)),
      order_by: [asc: s.position, asc: s.id],
      limit: 1
    )
    |> Repo.one()
  end

  # Marks the current song as played and points the room at `next`.
  defp play_song(%Room{} = room, current, next) do
    Repo.transaction(fn ->
      {:ok, _} = current |> Ecto.Changeset.change(played_at: utc_now()) |> Repo.update()

      {:ok, _} = restart_playback(next)

      {:ok, _room} =
        update_room(room,
          current_song_id: next.id,
          play_history: push_history(room, current.id),
          forward_history: []
        )

      next
    end)
  end

  # Plays the song "previous" walked back from, and restores the play history
  # so next/previous keep moving over the same list.
  defp play_forward(%Room{} = room, %RoomSong{} = song, forward_history) do
    Repo.transaction(fn ->
      if current = current_song(room) do
        {:ok, _} = current |> Ecto.Changeset.change(played_at: utc_now()) |> Repo.update()
      end

      {:ok, _} = restart_playback(song)

      {:ok, _room} =
        update_room(room,
          current_song_id: song.id,
          play_history: push_history(room, room.current_song_id),
          forward_history: forward_history
        )

      song
    end)
  end

  # Clears the cycle and starts the playlist over from the top (or a random song).
  defp start_cycle(%Room{} = room) do
    songs = list_playlist(room)

    case songs do
      [] ->
        {:error, :empty_queue}

      songs ->
        Repo.transaction(fn ->
          from(s in RoomSong, where: s.room_id == ^room.id and not s.discovered)
          |> Repo.update_all(
            set: [played_at: nil, playback_seconds: 0, position_updated_at: utc_now()]
          )

          song = if room.shuffle, do: Enum.random(songs), else: hd(songs)

          {:ok, _room} =
            update_room(room,
              current_song_id: song.id,
              play_history: push_history(room, room.current_song_id),
              forward_history: []
            )

          song
        end)
    end
  end

  # Keeps the room playing when the queue is exhausted: Discover picks a
  # similar song, otherwise the playlist loops (and stops when empty).
  defp continue_playlist(%Room{} = room, %RoomSong{} = current) do
    case next_or_discover(room) do
      {:ok, song} -> {:ok, song}
      {:error, :empty_queue} -> stop_playlist(room, current)
    end
  end

  # A Discover song when it is on, otherwise a new cycle of the playlist.
  defp next_or_discover(%Room{} = room) do
    if room.discover do
      case discover_next_song(room) do
        {:ok, song} -> {:ok, song}
        {:error, _reason} -> start_cycle(room)
      end
    else
      start_cycle(room)
    end
  end

  defp stop_playlist(%Room{} = room, current) do
    Repo.transaction(fn ->
      {:ok, _} = current |> Ecto.Changeset.change(played_at: utc_now()) |> Repo.update()

      {:ok, _room} =
        update_room(room, current_song_id: nil, is_playing: false, forward_history: [])
    end)

    {:error, :end_of_playlist}
  end

  # Restarts a song from the beginning: the stored position is reset and its
  # timestamp re-anchored. Without the fresh anchor `playback_position/2`
  # would project forward from a stale timestamp and jump the player far into
  # the song the moment it restarts.
  defp restart_playback(%RoomSong{} = song) do
    song
    |> Ecto.Changeset.change(
      played_at: nil,
      playback_seconds: 0,
      position_updated_at: utc_now()
    )
    |> Repo.update()
  end

  defp update_room(%Room{} = room, changes) do
    room
    |> Ecto.Changeset.change(changes)
    |> Repo.update()
  end

  defp reload_room(%Room{} = room), do: Repo.get!(Room, room.id)

  @doc """
  Removes a song from the room's playlist.

  When the current song is removed, playback moves on to the next one (or to a
  new cycle when it was the last one). Removing the last song clears the
  current song and pauses the room.
  """
  def remove_song(%Room{} = room, song_id) do
    Repo.transaction(fn ->
      room = Repo.get!(Room, room.id)

      with {id, ""} <- Integer.parse(to_string(song_id)),
           %RoomSong{} = song <- Repo.get_by(RoomSong, id: id, room_id: room.id) do
        current? = room.current_song_id == song.id

        {:ok, _song} = Repo.delete(song)

        # Move on after the delete so the queue never points at a removed song.
        if current?, do: move_on(room, song)

        song
      else
        _ -> Repo.rollback(:not_found)
      end
    end)
  end

  # Plays the song after a removed current one, looping when it was the last.
  defp move_on(%Room{} = room, %RoomSong{} = removed) do
    case pick_next(room, removed) do
      %RoomSong{} = next ->
        {:ok, _} = restart_playback(next)

        {:ok, _room} = update_room(room, current_song_id: next.id, forward_history: [])
        next

      nil ->
        case start_cycle(room) do
          {:ok, song} ->
            song

          {:error, :empty_queue} ->
            {:ok, _room} =
              update_room(room, current_song_id: nil, is_playing: false, forward_history: [])

            nil
        end
    end
  end

  @doc """
  Reorders the room's playlist to match the given list of song ids.

  The list must contain exactly the ids of the room's songs. Otherwise the
  playlist changed concurrently and `{:error, :stale_queue}` is returned.
  """
  def reorder_queue(%Room{} = room, song_ids) when is_list(song_ids) do
    song_ids = Enum.map(song_ids, &to_string/1)

    Repo.transaction(fn ->
      songs = list_playlist(room)
      by_id = Map.new(songs, &{Integer.to_string(&1.id), &1})

      if Enum.sort(song_ids) == songs |> Enum.map(&Integer.to_string(&1.id)) |> Enum.sort() do
        song_ids
        |> Enum.with_index(1)
        |> Enum.each(fn {id, position} ->
          by_id[id]
          |> Ecto.Changeset.change(position: position)
          |> Repo.update!()
        end)
      else
        Repo.rollback(:stale_queue)
      end
    end)
  end

  @doc """
  Stores the playback timestamp (in seconds) of a song in the room.

  Used to resume a song where it left off after a refresh, a closed tab or
  a reconnect.
  """
  def save_song_position(%Room{} = room, song_id, seconds)
      when is_integer(seconds) and seconds >= 0 do
    with {id, ""} <- Integer.parse(to_string(song_id)),
         %RoomSong{} = song <- Repo.get_by(RoomSong, id: id, room_id: room.id) do
      song
      |> Ecto.Changeset.change(playback_seconds: seconds, position_updated_at: utc_now())
      |> Repo.update()
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Estimates the current playback position (in seconds) of a song.

  While the room is playing, the last stored position is projected forward
  from the moment it was saved, so a listener joining mid-song starts where
  the room is now instead of where it was up to a few seconds ago.
  """
  def playback_position(%Room{} = room, %RoomSong{} = song) do
    if room.is_playing do
      elapsed =
        case song.position_updated_at do
          nil -> 0
          saved_at -> max(DateTime.diff(utc_now(), saved_at), 0)
        end

      song.playback_seconds + elapsed
    else
      song.playback_seconds
    end
  end

  ## Discover

  @discover_results 10
  @discover_attempts 3
  # Channels below this many subscribers are only used when nothing bigger is
  # in the results, so nameless covers do not sneak in.
  @min_channel_subscribers 10_000

  @doc """
  Plays a song similar to the ones in the queue without adding it to the
  queue.

  The artists in the queue drive the search, and songs already in the room
  (or already discovered in this session) are skipped. Returns `{:ok, song}`
  or `{:error, reason}`.
  """
  def discover_next_song(%Room{} = room) do
    room = reload_room(room)

    if room.discover do
      case find_discovered_song(room) do
        {:ok, item} -> play_discovered_song(room, item)
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :discover_off}
    end
  end

  @doc """
  Ends the current discover session, so its songs can be played again.

  Called when Discover is turned off and when the room fills up again after
  everybody left.
  """
  def end_discover_session(%Room{} = room) do
    room = reload_room(room)

    if room.discover do
      {:ok, _room} = update_room(room, discover_session: room.discover_session + 1)
      prune_discovered_songs(room)
    end

    :ok
  end

  defp find_discovered_song(%Room{} = room) do
    songs = list_playlist(room)
    known = known_songs(room)

    Enum.reduce_while(
      Discovery.queries(songs, @discover_attempts),
      {:error, :no_results},
      fn query, _acc ->
        case YouTube.search(query, nil, @discover_results) do
          {:ok, %{items: items}} ->
            case best_candidate(items, known) do
              nil -> {:cont, {:error, :no_results}}
              item -> {:halt, {:ok, item}}
            end

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end
    )
  end

  # Official and lyric videos first, medleys only when nothing else is fresh,
  # and small channels only when no bigger one is available.
  defp best_candidate(items, known) do
    fresh = Enum.filter(items, &fresh?(&1, known))

    subscribers =
      case YouTube.channel_subscribers(Enum.map(fresh, & &1.channel_id)) do
        {:ok, subscribers} -> subscribers
        {:error, _reason} -> %{}
      end

    fresh
    |> Enum.map(&{&1, Map.get(subscribers, &1.channel_id) || 0})
    |> keep_popular_channels()
    |> Enum.min_by(
      fn {item, channel_subscribers} ->
        {Discovery.rank(item.title), -channel_subscribers}
      end,
      fn -> nil end
    )
    |> case do
      nil -> nil
      {item, _subscribers} -> item
    end
  end

  defp keep_popular_channels(candidates) do
    popular =
      Enum.filter(candidates, fn {_item, subscribers} ->
        subscribers >= @min_channel_subscribers
      end)

    if popular == [], do: candidates, else: popular
  end

  # Songs that must not be picked again: the queue, discoveries of the
  # current session (older discoveries are eligible again) and the song that
  # is playing right now.
  defp known_songs(%Room{} = room) do
    from(s in RoomSong,
      where:
        s.room_id == ^room.id and
          (not s.discovered or s.discover_session == ^room.discover_session or
             s.id == ^(room.current_song_id || -1)),
      select: {s.youtube_id, s.title}
    )
    |> Repo.all()
    |> Enum.reduce(%{ids: MapSet.new(), titles: MapSet.new()}, fn {id, title}, known ->
      %{
        ids: MapSet.put(known.ids, id),
        titles: MapSet.put(known.titles, Discovery.normalize_title(title))
      }
    end)
  end

  defp fresh?(item, known) do
    not MapSet.member?(known.ids, item.youtube_id) and
      not MapSet.member?(known.titles, Discovery.normalize_title(item.title))
  end

  defp play_discovered_song(%Room{} = room, item) do
    Repo.transaction(fn ->
      if current = current_song(room) do
        {:ok, _} = current |> Ecto.Changeset.change(played_at: utc_now()) |> Repo.update()
      end

      {:ok, song} =
        %RoomSong{room_id: room.id, discovered: true, discover_session: room.discover_session}
        |> RoomSong.changeset(%{
          "youtube_id" => item.youtube_id,
          "title" => item.title,
          "thumbnail_url" => item.thumbnail_url,
          "position" => next_position(room)
        })
        |> Repo.insert()

      {:ok, _room} =
        update_room(room,
          current_song_id: song.id,
          is_playing: true,
          play_history: push_history(room, room.current_song_id),
          forward_history: []
        )

      song
    end)
  end

  # Keeps Discover songs the play history still points at: "previous" and
  # "next" must be able to replay them even after their session ends. They are
  # pruned once they fall out of both histories.
  defp prune_discovered_songs(%Room{} = room) do
    history = room.play_history ++ room.forward_history

    from(s in RoomSong,
      where:
        s.room_id == ^room.id and s.discovered and
          s.id != ^(room.current_song_id || -1) and s.id not in ^history
    )
    |> Repo.delete_all()
  end

  ## Playback

  @doc """
  Stores the playback state (playing/paused) of a room.
  """
  def set_playing(%Room{} = room, playing) when is_boolean(playing) do
    room
    |> Room.playback_changeset(%{is_playing: playing})
    |> Repo.update()
  end

  @doc """
  Stores whether the room shuffles the next song.
  """
  def set_shuffle(%Room{} = room, value) when is_boolean(value) do
    room
    |> Room.playback_changeset(%{shuffle: value})
    |> Repo.update()
  end

  @doc """
  Stores whether the room discovers similar songs on its own.

  Turning Discover on starts a new session: songs discovered earlier can be
  played again.
  """
  def set_discover(%Room{} = room, value) when is_boolean(value) do
    room = reload_room(room)

    changeset = Room.playback_changeset(room, %{discover: value})

    changeset =
      if value do
        Ecto.Changeset.change(changeset, discover_session: room.discover_session + 1)
      else
        changeset
      end

    case Repo.update(changeset) do
      {:ok, updated} = ok ->
        if not value, do: prune_discovered_songs(updated)
        ok

      error ->
        error
    end
  end

  @doc """
  Stores whether the room repeats the current song when it ends.
  """
  def set_loop_song(%Room{} = room, value) when is_boolean(value) do
    room
    |> Room.playback_changeset(%{loop_song: value})
    |> Repo.update()
  end

  @doc """
  Stores whether the room is in DJ mode, where only the host can change the
  queue or add songs.
  """
  def set_dj_mode(%Room{} = room, value) when is_boolean(value) do
    room
    |> Room.playback_changeset(%{dj_mode: value})
    |> Repo.update()
  end

  defp utc_now do
    DateTime.utc_now() |> DateTime.truncate(:second)
  end

  ## PubSub

  @doc """
  Subscribes the current process to updates for the given room.
  """
  def subscribe_room(%Room{} = room) do
    Phoenix.PubSub.subscribe(Beamjam.PubSub, room_topic(room))
  end

  @doc """
  Broadcasts a room update to everyone watching the room.
  """
  def broadcast_room(%Room{} = room, event) when is_atom(event) do
    Phoenix.PubSub.broadcast(Beamjam.PubSub, room_topic(room), {event, room})
  end

  @doc """
  Broadcasts the position of a playing song so every listener can correct
  their player when it drifts.
  """
  def broadcast_playback_tick(%Room{} = room, song_id, seconds) do
    Phoenix.PubSub.broadcast(
      Beamjam.PubSub,
      room_topic(room),
      {:playback_tick, song_id, seconds}
    )
  end

  @doc """
  Broadcasts a forced resync so every listener's player jumps to the exact
  same timestamp of the song, whether it is playing or paused.
  """
  def broadcast_playback_resync(%Room{} = room, song_id, seconds, playing) do
    Phoenix.PubSub.broadcast(
      Beamjam.PubSub,
      room_topic(room),
      {:playback_resync, song_id, seconds, playing}
    )
  end

  defp room_topic(%Room{} = room), do: "room:#{room.id}"
end
