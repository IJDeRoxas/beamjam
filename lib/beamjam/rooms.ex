defmodule Beamjam.Rooms do
  @moduledoc """
  The Rooms context: rooms, their queues and playback state.
  """

  import Ecto.Query, warn: false

  alias Beamjam.Accounts.Scope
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

  @discover_threshold 3
  @discover_batch 5

  @doc """
  Returns the room's playlist: every song in the room, in queue order.
  """
  def list_playlist(%Room{} = room) do
    from(s in RoomSong,
      where: s.room_id == ^room.id,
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
      where: s.room_id == ^room.id,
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
  this cycle. When the playlist is exhausted a new cycle starts from the top
  (or a random song in shuffle) so the queue keeps looping. Only when the
  playlist is empty is the current song cleared and the room paused, returning
  `{:error, :end_of_playlist}`.
  """
  def advance_queue(%Room{} = room, expected_song_id \\ nil) do
    room = reload_room(room)
    current = current_song(room)

    cond do
      current == nil ->
        {:error, :empty_queue}

      expected_song_id && to_string(current.id) != to_string(expected_song_id) ->
        {:error, :stale}

      true ->
        case pick_next(room, current) do
          nil ->
            case start_cycle(room) do
              {:ok, song} -> {:ok, song}
              {:error, :empty_queue} -> stop_playlist(room, current)
            end

          next ->
            play_song(room, current, next)
        end
    end
  end

  @doc """
  Plays the next song, starting a new cycle when the playlist is exhausted.
  """
  def next_song(%Room{} = room) do
    room = reload_room(room)

    result =
      case current_song(room) do
        nil ->
          start_cycle(room)

        current ->
          case pick_next(room, current) do
            nil -> start_cycle(room)
            next -> play_song(room, current, next)
          end
      end

    with {:ok, song} <- result do
      {:ok, _room} = set_playing(room, true)
      {:ok, song}
    end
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
          {:ok, _song} =
            song
            |> Ecto.Changeset.change(played_at: nil, playback_seconds: 0)
            |> Repo.update()

          {:ok, _room} = update_room(room, current_song_id: song.id, is_playing: true)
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
        with {:ok, _song} <- start_cycle(room) do
          set_playing(room, true)
        end

      _song ->
        set_playing(room, true)
    end
  end

  defp pick_next(%Room{shuffle: true} = room, current) do
    songs =
      from(s in RoomSong,
        where: s.room_id == ^room.id and s.id != ^current.id and is_nil(s.played_at)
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
        s.room_id == ^room.id and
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

      {:ok, _} =
        next |> Ecto.Changeset.change(played_at: nil, playback_seconds: 0) |> Repo.update()

      {:ok, _room} = update_room(room, current_song_id: next.id)
      next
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
          from(s in RoomSong, where: s.room_id == ^room.id)
          |> Repo.update_all(set: [played_at: nil, playback_seconds: 0])

          song = if room.shuffle, do: Enum.random(songs), else: hd(songs)
          {:ok, _room} = update_room(room, current_song_id: song.id)
          song
        end)
    end
  end

  defp stop_playlist(%Room{} = room, current) do
    Repo.transaction(fn ->
      {:ok, _} = current |> Ecto.Changeset.change(played_at: utc_now()) |> Repo.update()
      {:ok, _room} = update_room(room, current_song_id: nil, is_playing: false)
    end)

    {:error, :end_of_playlist}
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
        {:ok, _} =
          next
          |> Ecto.Changeset.change(played_at: nil, playback_seconds: 0)
          |> Repo.update()

        {:ok, _room} = update_room(room, current_song_id: next.id)
        next

      nil ->
        case start_cycle(room) do
          {:ok, song} ->
            song

          {:error, :empty_queue} ->
            {:ok, _room} = update_room(room, current_song_id: nil, is_playing: false)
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
      |> Ecto.Changeset.change(playback_seconds: seconds)
      |> Repo.update()
    else
      _ -> {:error, :not_found}
    end
  end

  ## Discover

  @doc """
  Tops up the playlist with similar songs when Discover is on and the room is
  running low.

  Returns `{:ok, count}` with the number of songs added.
  """
  def maybe_discover(%Room{} = room) do
    room = reload_room(room)

    if room.discover and upcoming_count(room) < @discover_threshold do
      discover_songs(room)
    else
      {:ok, 0}
    end
  end

  @doc """
  Searches YouTube for songs similar to the current one and appends them to
  the playlist. Existing songs are never changed.
  """
  def discover_songs(%Room{} = room) do
    room = reload_room(room)

    case seed_song(room) do
      nil ->
        {:error, :no_seed}

      seed ->
        case YouTube.search(discovery_query(seed.title), nil, @discover_batch * 2) do
          {:ok, %{items: items}} ->
            known =
              from(s in RoomSong, where: s.room_id == ^room.id, select: s.youtube_id)
              |> Repo.all()
              |> MapSet.new()

            {added, _known} =
              Enum.reduce_while(items, {0, known}, fn item, {added, known} ->
                cond do
                  added >= @discover_batch ->
                    {:halt, {added, known}}

                  MapSet.member?(known, item.youtube_id) ->
                    {:cont, {added, known}}

                  true ->
                    {:ok, _song} =
                      add_song(room, %{
                        "youtube_id" => item.youtube_id,
                        "title" => item.title,
                        "thumbnail_url" => item.thumbnail_url
                      })

                    {:cont, {added + 1, MapSet.put(known, item.youtube_id)}}
                end
              end)

            {:ok, added}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  # The current song is the best seed, falling back to the last played one.
  defp seed_song(%Room{} = room) do
    current_song(room) ||
      from(s in RoomSong,
        where: s.room_id == ^room.id and not is_nil(s.played_at),
        order_by: [desc: s.played_at, desc: s.id],
        limit: 1
      )
      |> Repo.one()
  end

  defp upcoming_count(%Room{} = room) do
    from(s in RoomSong,
      where:
        s.room_id == ^room.id and is_nil(s.played_at) and s.id != ^(room.current_song_id || -1)
    )
    |> Repo.aggregate(:count)
  end

  # Strips common YouTube noise like "(Official Video)" from the seed title.
  defp discovery_query(title) do
    query =
      title
      |> to_string()
      |> String.replace(~r/[\(\[][^\)\]]*[\)\]]/, " ")
      |> String.replace(~r/\b(official|video|lyrics?|audio|hd|hq|mv|live|remaster(ed)?)\b/i, " ")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

    if query == "", do: to_string(title), else: query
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
  """
  def set_discover(%Room{} = room, value) when is_boolean(value) do
    room
    |> Room.playback_changeset(%{discover: value})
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

  defp room_topic(%Room{} = room), do: "room:#{room.id}"
end
