defmodule Beamjam.RoomsTest do
  use Beamjam.DataCase

  alias Beamjam.Rooms
  alias Beamjam.Rooms.Room

  import Beamjam.AccountsFixtures, only: [user_scope_fixture: 0]
  import Beamjam.RoomsFixtures

  describe "rooms" do
    test "create_room/2 slugifies the name and deduplicates slugs" do
      scope = user_scope_fixture()

      assert {:ok, %Room{} = room} = Rooms.create_room(scope, %{"name" => "My Room!"})
      assert room.slug == "my-room"
      assert room.user_id == scope.user.id

      assert {:ok, %Room{} = room} = Rooms.create_room(scope, %{"name" => "My Room!"})
      assert room.slug == "my-room-2"
    end

    test "create_room/2 with invalid data returns error changeset" do
      scope = user_scope_fixture()
      assert {:error, %Ecto.Changeset{}} = Rooms.create_room(scope, %{"name" => nil})
    end

    test "update_room/3 regenerates the slug when the name changes" do
      scope = user_scope_fixture()
      room = room_fixture(scope, %{name: "Old name"})

      assert {:ok, %Room{} = room} = Rooms.update_room(scope, room, %{"name" => "New name"})
      assert room.name == "New name"
      assert room.slug == "new-name"
    end

    test "update_room/3 raises when the room belongs to another user" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      room = room_fixture(scope)

      assert_raise MatchError, fn ->
        Rooms.update_room(other_scope, room, %{"name" => "Hijacked"})
      end
    end

    test "list_rooms/2 paginates" do
      scope = user_scope_fixture()
      for i <- 1..12, do: room_fixture(scope, %{name: "Room #{i}"})

      assert {rooms, meta} = Rooms.list_rooms(scope, %{"page" => "1", "page_size" => "10"})
      assert length(rooms) == 10
      assert meta.total_count == 12
      assert meta.total_pages == 2

      assert {rooms, meta} = Rooms.list_rooms(scope, %{"page" => "2", "page_size" => "10"})
      assert length(rooms) == 2
      assert meta.current_page == 2
    end

    test "list_rooms/2 only returns rooms owned by the scope" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      room = room_fixture(scope, %{name: "Mine"})
      _other = room_fixture(other_scope, %{name: "Theirs"})

      assert {[%Room{id: id}], _meta} = Rooms.list_rooms(scope)
      assert id == room.id
    end

    test "list_rooms/2 filters by name" do
      scope = user_scope_fixture()
      room = room_fixture(scope, %{name: "Lofi beats"})
      _other = room_fixture(scope, %{name: "Rock classics"})

      params = %{
        "filters" => %{"0" => %{"field" => "name", "op" => "ilike_and", "value" => "lofi"}}
      }

      assert {rooms, meta} = Rooms.list_rooms(scope, params)
      assert [%Room{id: id}] = rooms
      assert id == room.id
      assert meta.total_count == 1
    end

    test "list_rooms/2 sorts by name" do
      scope = user_scope_fixture()
      room_fixture(scope, %{name: "Zebra"})
      room_fixture(scope, %{name: "Alpha"})

      assert {[%Room{name: "Alpha"}, %Room{name: "Zebra"}], _meta} =
               Rooms.list_rooms(scope, %{"order_by" => ["name"], "order_directions" => ["asc"]})
    end

    test "delete_room/2 deletes the room and its songs" do
      scope = user_scope_fixture()
      room = room_fixture(scope)
      room_song_fixture(room)

      assert {:ok, %Room{}} = Rooms.delete_room(scope, room)
      assert_raise Ecto.NoResultsError, fn -> Rooms.get_room_by_slug!(room.slug) end
    end

    test "delete_room/2 raises when the room belongs to another user" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      room = room_fixture(scope)

      assert_raise MatchError, fn -> Rooms.delete_room(other_scope, room) end
    end

    test "get_room_by_slug!/1 and get_user_room!/2" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      room = room_fixture(scope)

      assert Rooms.get_room_by_slug!(room.slug).id == room.id
      assert Rooms.get_user_room!(scope, room.slug).id == room.id

      assert_raise Ecto.NoResultsError, fn ->
        Rooms.get_user_room!(other_scope, room.slug)
      end
    end

    test "set_dj_mode/2 stores the DJ mode flag" do
      room = room_fixture(user_scope_fixture())
      refute room.dj_mode

      assert {:ok, room} = Rooms.set_dj_mode(room, true)
      assert room.dj_mode
      assert Rooms.get_room_by_slug!(room.slug).dj_mode
    end
  end

  describe "playlist" do
    test "add_song/2 appends songs and the first one becomes current" do
      room = room_fixture(user_scope_fixture())

      first = room_song_fixture(room, %{title: "First"})
      second = room_song_fixture(room, %{title: "Second"})

      assert first.position == 1
      assert second.position == 2
      assert Rooms.current_song(reload(room)).id == first.id
      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["First", "Second"]
    end

    test "advance_queue/1 plays the next song and loops back to the start" do
      room = room_fixture(user_scope_fixture())

      first = room_song_fixture(room, %{title: "First"})
      second = room_song_fixture(room, %{title: "Second"})
      {:ok, _room} = Rooms.set_playing(room, true)

      assert {:ok, %{id: id}} = Rooms.advance_queue(reload(room))
      assert id == second.id
      assert Rooms.current_song(reload(room)).id == second.id
      assert Enum.find(Rooms.list_playlist(room), &(&1.id == first.id)).played_at

      # A late "ended" event for an already-played song must not skip again.
      assert {:error, :stale} = Rooms.advance_queue(reload(room), first.id)
      assert Rooms.current_song(reload(room)).id == second.id

      # The queue loops instead of stopping: the first song plays again.
      assert {:ok, %{id: id}} = Rooms.advance_queue(reload(room))
      assert id == first.id
      room = reload(room)
      assert room.current_song_id == first.id
      assert room.is_playing
      assert Enum.all?(Rooms.list_playlist(room), &is_nil(&1.played_at))
    end

    test "advance_queue/1 restarts a one-song queue" do
      room = room_fixture(user_scope_fixture())
      song = room_song_fixture(room, %{title: "Only"})
      {:ok, _room} = Rooms.set_playing(room, true)
      {:ok, _song} = Rooms.save_song_position(room, song.id, 42)

      assert {:ok, %{id: id}} = Rooms.advance_queue(reload(room))
      assert id == song.id
      room = reload(room)
      assert room.current_song_id == song.id
      assert room.is_playing
      assert Rooms.current_song(room).playback_seconds == 0
    end

    test "restarting a song re-anchors the projected position" do
      room = room_fixture(user_scope_fixture())
      song = room_song_fixture(room, %{title: "Only"})
      {:ok, _room} = Rooms.set_playing(room, true)
      {:ok, _} = Rooms.save_song_position(room, song.id, 42)

      # Pretend the position was stored two minutes ago: the projection runs
      # far ahead of the song.
      Rooms.current_song(reload(room))
      |> Ecto.Changeset.change(
        position_updated_at:
          DateTime.utc_now() |> DateTime.add(-120, :second) |> DateTime.truncate(:second)
      )
      |> Beamjam.Repo.update!()

      assert Rooms.playback_position(reload(room), Rooms.current_song(reload(room))) >= 160

      # Restarting (a one-song queue loops) resets the position and the
      # anchor instead of inheriting the stale projection.
      assert {:ok, _song} = Rooms.advance_queue(reload(room), song.id)
      room = reload(room)
      assert Rooms.current_song(room).playback_seconds == 0
      assert Rooms.playback_position(room, Rooms.current_song(room)) in 0..1
    end

    test "next_song/1 starts a new cycle when the playlist is exhausted" do
      room = room_fixture(user_scope_fixture())

      first = room_song_fixture(room, %{title: "First"})
      _second = room_song_fixture(room, %{title: "Second"})
      {:ok, _} = Rooms.save_song_position(room, first.id, 30)

      {:ok, _} = Rooms.advance_queue(reload(room))

      assert {:ok, %{id: id}} = Rooms.next_song(reload(room))
      assert id == first.id
      assert Rooms.get_room_by_slug!(room.slug).is_playing
      assert Enum.all?(Rooms.list_playlist(room), &is_nil(&1.played_at))
      # A fresh cycle starts songs over.
      assert Rooms.current_song(reload(room)).playback_seconds == 0
    end

    test "start_song/2 jumps to a song and starts playing" do
      room = room_fixture(user_scope_fixture())

      _first = room_song_fixture(room, %{title: "First"})
      second = room_song_fixture(room, %{title: "Second"})
      {:ok, _} = Rooms.save_song_position(room, second.id, 33)

      assert {:ok, %{id: id}} = Rooms.start_song(reload(room), second.id)
      assert id == second.id

      room = reload(room)
      assert room.current_song_id == second.id
      assert room.is_playing
      # Switching songs starts them over.
      assert Rooms.current_song(room).playback_seconds == 0

      # Selecting the current song resumes it without restarting.
      {:ok, _} = Rooms.save_song_position(room, second.id, 20)
      {:ok, _} = Rooms.set_playing(room, false)
      assert {:ok, %{id: ^id}} = Rooms.start_song(reload(room), second.id)
      assert Rooms.current_song(reload(room)).playback_seconds == 20
    end

    test "previous_song/1 walks back through the play history" do
      room = room_fixture(user_scope_fixture())
      first = room_song_fixture(room, %{title: "First", youtube_id: "vid-1"})
      _second = room_song_fixture(room, %{title: "Second", youtube_id: "vid-2"})
      _third = room_song_fixture(room, %{title: "Third", youtube_id: "vid-3"})

      # Nothing played yet.
      assert {:error, :no_previous} = Rooms.previous_song(room)

      assert {:ok, _} = Rooms.advance_queue(room, first.id)
      second = Rooms.current_song(reload(room))
      assert second.youtube_id == "vid-2"

      assert {:ok, _} = Rooms.advance_queue(reload(room), second.id)
      assert Rooms.current_song(reload(room)).youtube_id == "vid-3"

      # Repeated presses walk further back, not just one song.
      assert {:ok, song} = Rooms.previous_song(reload(room))
      assert song.youtube_id == "vid-2"

      assert {:ok, song} = Rooms.previous_song(reload(room))
      assert song.youtube_id == "vid-1"
      assert Rooms.current_song(reload(room)).id == first.id

      # The song we came from is queued again.
      assert Enum.find(Rooms.list_playlist(room), &(&1.youtube_id == "vid-3")).played_at == nil
    end

    test "shuffle plays every song once per cycle" do
      room = room_fixture(user_scope_fixture())
      songs = for i <- 1..3, do: room_song_fixture(room, %{title: "Song #{i}"})
      {:ok, _room} = Rooms.set_shuffle(room, true)

      played =
        Enum.reduce(1..2, [Rooms.current_song(reload(room)).id], fn _, acc ->
          {:ok, song} = Rooms.advance_queue(reload(room))
          [song.id | acc]
        end)

      assert Enum.sort(played) == Enum.sort(Enum.map(songs, & &1.id))

      # Every song played once: a new cycle starts instead of stopping.
      assert {:ok, song} = Rooms.advance_queue(reload(room))
      assert song.id in Enum.map(songs, & &1.id)
      assert Enum.all?(Rooms.list_playlist(room), &is_nil(&1.played_at))
    end

    test "loop repeats the current song instead of advancing" do
      room = room_fixture(user_scope_fixture())
      first = room_song_fixture(room, %{title: "First", youtube_id: "vid-1"})
      _second = room_song_fixture(room, %{title: "Second", youtube_id: "vid-2"})
      {:ok, _} = Rooms.save_song_position(room, first.id, 42)
      {:ok, room} = Rooms.set_loop_song(room, true)

      assert {:ok, song} = Rooms.advance_queue(reload(room), first.id)
      assert song.id == first.id
      assert Rooms.current_song(reload(room)).id == first.id
      assert Rooms.current_song(reload(room)).playback_seconds == 0

      # The loop never traps the room: next still moves on.
      assert {:ok, next} = Rooms.next_song(reload(room))
      assert next.id != first.id
    end

    test "discover_next_song/1 plays a similar song without adding it to the queue" do
      room = room_fixture(user_scope_fixture())
      queued = room_song_fixture(room, %{title: "Some Artist - Some song", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube([youtube_item("vid-2", "Another Artist - Similar one")], %{
        "vid-1" => "Some ArtistVEVO"
      })

      stub_music_brainz([%{"name" => "rock", "count" => 3}])

      assert {:ok, song} = Rooms.discover_next_song(room)
      assert song.discovered
      assert song.youtube_id == "vid-2"
      assert Rooms.current_song(reload(room)).id == song.id
      assert reload(room).is_playing

      # The queue itself is untouched.
      assert Enum.map(Rooms.list_playlist(room), & &1.id) == [queued.id]
    end

    test "discover_next_song/1 skips repeats within a session but not after it ends" do
      room = room_fixture(user_scope_fixture())
      room_song_fixture(room, %{title: "Artist - First", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube([youtube_item("vid-2", "Artist - Second")], %{"vid-1" => "Artist"})
      stub_music_brainz([])

      assert {:ok, first} = Rooms.discover_next_song(room)
      assert first.youtube_id == "vid-2"

      # The same result is now skipped, the next fresh one is played.
      stub_youtube(
        [youtube_item("vid-2", "Artist - Second"), youtube_item("vid-3", "Artist - Third")],
        %{"vid-1" => "Artist"}
      )

      assert {:ok, second} = Rooms.discover_next_song(reload(room))
      assert second.youtube_id == "vid-3"

      # Leaving the room / turning Discover off ends the session: old
      # discoveries become playable again.
      :ok = Rooms.end_discover_session(reload(room))
      stub_youtube([youtube_item("vid-2", "Artist - Second")], %{"vid-1" => "Artist"})

      assert {:ok, again} = Rooms.discover_next_song(reload(room))
      assert again.youtube_id == "vid-2"
    end

    test "advance_queue/2 plays a Discover song when the queue is exhausted" do
      room = room_fixture(user_scope_fixture())
      queued = room_song_fixture(room, %{title: "Artist - Only", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube([youtube_item("vid-2", "Artist - Similar")], %{"vid-1" => "Artist"})
      stub_music_brainz([])

      assert {:ok, song} = Rooms.advance_queue(room, queued.id)
      assert song.discovered
      assert song.youtube_id == "vid-2"
      assert Enum.map(Rooms.list_playlist(room), & &1.id) == [queued.id]
    end

    test "discover_next_song/1 prefers official and lyric videos over medleys" do
      room = room_fixture(user_scope_fixture())
      room_song_fixture(room, %{title: "Artist - First", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube(
        [
          youtube_item("vid-medley", "Artist - Greatest Hits Medley"),
          youtube_item("vid-plain", "Artist - Second (live at home)"),
          youtube_item("vid-lyrics", "Artist - Second (Lyrics)")
        ],
        %{"vid-1" => "Artist"}
      )

      stub_music_brainz([])

      assert {:ok, song} = Rooms.discover_next_song(room)
      assert song.youtube_id == "vid-lyrics"

      # A medley is still played when nothing better is available.
      stub_youtube([youtube_item("vid-medley", "Artist - Greatest Hits Medley")], %{
        "vid-1" => "Artist"
      })

      assert {:ok, medley} = Rooms.discover_next_song(reload(room))
      assert medley.youtube_id == "vid-medley"
    end

    test "discover_next_song/1 prefers channels with many subscribers over low quality covers" do
      room = room_fixture(user_scope_fixture())
      room_song_fixture(room, %{title: "Artist - First", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube(
        [
          youtube_item("vid-cover", "Artist - Second (Cover)", "chan-cover"),
          youtube_item("vid-big", "Artist - Second (Cover)", "chan-big")
        ],
        %{"vid-1" => "Artist"},
        %{"chan-cover" => 12, "chan-big" => 2_000_000}
      )

      stub_music_brainz([])

      assert {:ok, song} = Rooms.discover_next_song(room)
      assert song.youtube_id == "vid-big"
    end

    test "next_song/1 keeps discovering once the queue is exhausted" do
      room = room_fixture(user_scope_fixture())
      queued = room_song_fixture(room, %{title: "Artist - Only", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_youtube(
        [youtube_item("vid-2", "Artist - Second"), youtube_item("vid-3", "Artist - Third")],
        %{"vid-1" => "Artist"}
      )

      stub_music_brainz([])

      assert {:ok, first} = Rooms.advance_queue(room, queued.id)
      assert first.youtube_id == "vid-2"

      # Clicking next after the queue ran out keeps Discover going.
      assert {:ok, second} = Rooms.next_song(reload(room))
      assert second.discovered
      assert second.youtube_id == "vid-3"
    end

    test "discover_next_song/1 does nothing when Discover is off" do
      room = room_fixture(user_scope_fixture())
      room_song_fixture(room)

      assert {:error, :discover_off} = Rooms.discover_next_song(room)
    end

    test "remove_song/2 moves on when the current song is removed" do
      room = room_fixture(user_scope_fixture())

      first = room_song_fixture(room, %{title: "First"})
      second = room_song_fixture(room, %{title: "Second"})

      assert {:ok, _} = Rooms.remove_song(room, first.id)
      assert Rooms.get_room_by_slug!(room.slug).current_song_id == second.id
      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["Second"]

      assert {:ok, _} = Rooms.remove_song(room, second.id)
      assert Rooms.get_room_by_slug!(room.slug).current_song_id == nil

      other_room = room_fixture(user_scope_fixture())
      other_song = room_song_fixture(other_room)
      assert {:error, :not_found} = Rooms.remove_song(room, other_song.id)
    end

    test "reorder_queue/2 reorders the playlist and rejects stale orders" do
      room = room_fixture(user_scope_fixture())

      first = room_song_fixture(room, %{title: "First"})
      second = room_song_fixture(room, %{title: "Second"})
      third = room_song_fixture(room, %{title: "Third"})

      assert {:ok, _} = Rooms.reorder_queue(room, [third.id, first.id, second.id])
      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["Third", "First", "Second"]

      # Missing or unknown ids mean the client's view is out of date.
      assert {:error, :stale_queue} = Rooms.reorder_queue(room, [first.id, second.id])
      assert {:error, :stale_queue} = Rooms.reorder_queue(room, [first.id, second.id, 0])
      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["Third", "First", "Second"]
    end

    test "save_song_position/3 stores the playback timestamp" do
      room = room_fixture(user_scope_fixture())
      song = room_song_fixture(room)

      assert {:ok, saved} = Rooms.save_song_position(room, song.id, 42)
      assert saved.playback_seconds == 42
      assert saved.position_updated_at
      assert Rooms.current_song(reload(room)).playback_seconds == 42

      assert {:error, :not_found} = Rooms.save_song_position(room, 0, 42)
    end

    test "playback_position/2 projects the stored position while playing" do
      room = room_fixture(user_scope_fixture())
      song = room_song_fixture(room)

      assert {:ok, _room} = Rooms.set_playing(room, true)
      assert {:ok, saved} = Rooms.save_song_position(room, song.id, 42)

      # While paused the estimate is exactly the stored position.
      assert Rooms.playback_position(%{room | is_playing: false}, saved) == 42

      # Pretend the position was stored ten seconds ago: the estimate moves on.
      saved
      |> Ecto.Changeset.change(
        position_updated_at:
          DateTime.utc_now() |> DateTime.add(-10, :second) |> DateTime.truncate(:second)
      )
      |> Beamjam.Repo.update!()

      room = reload(room)
      assert Rooms.playback_position(room, Rooms.current_song(room)) in 52..53
    end

    test "previous_song/1 remembers the last song of a finished cycle" do
      room = room_fixture(user_scope_fixture())
      first = room_song_fixture(room, %{title: "First", youtube_id: "vid-1"})
      _second = room_song_fixture(room, %{title: "Second", youtube_id: "vid-2"})
      _third = room_song_fixture(room, %{title: "Third", youtube_id: "vid-3"})

      # Play through the whole queue: the cycle restarts at the first song.
      for _ <- 1..3 do
        current = Rooms.current_song(reload(room))
        assert {:ok, _} = Rooms.advance_queue(reload(room), current.id)
      end

      assert Rooms.current_song(reload(room)).id == first.id

      # Previous goes back to the last song that played, not the last in queue.
      assert {:ok, song} = Rooms.previous_song(reload(room))
      assert song.youtube_id == "vid-3"
    end

    test "previous_song/1 goes back to the last played Discover song" do
      room = room_fixture(user_scope_fixture())
      queued = room_song_fixture(room, %{title: "Artist - Only", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_music_brainz([])
      stub_youtube([youtube_item("vid-2", "Artist - Second")], %{"vid-1" => "Artist"})

      # The queue runs out and Discover takes over.
      assert {:ok, first} = Rooms.advance_queue(room, queued.id)
      assert first.discovered

      stub_youtube([youtube_item("vid-3", "Artist - Third")], %{"vid-1" => "Artist"})
      assert {:ok, second} = Rooms.next_song(reload(room))
      assert second.discovered

      # Previous replays the Discover song that played last, instead of
      # jumping back to the last queued song.
      assert {:ok, song} = Rooms.previous_song(reload(room))
      assert song.id == first.id

      # The list is persisted: next walks forward to the song we came from
      # instead of discovering a new one or jumping to the queue.
      assert reload(room).forward_history == [second.id]
      assert {:ok, song} = Rooms.next_song(reload(room))
      assert song.id == second.id
      assert reload(room).forward_history == []
    end

    test "previous_song/1 goes back after a Discover session ends" do
      room = room_fixture(user_scope_fixture())
      queued = room_song_fixture(room, %{title: "Artist - Only", youtube_id: "vid-1"})
      {:ok, room} = Rooms.set_discover(room, true)

      stub_music_brainz([])
      stub_youtube([youtube_item("vid-2", "Artist - Second")], %{"vid-1" => "Artist"})
      assert {:ok, first} = Rooms.advance_queue(room, queued.id)

      stub_youtube([youtube_item("vid-3", "Artist - Third")], %{"vid-1" => "Artist"})
      assert {:ok, second} = Rooms.next_song(reload(room))

      # Opening the room when nobody is listening ends the old session and
      # prunes its Discover songs.
      :ok = Rooms.end_discover_session(reload(room))

      # Previous still replays the last Discover song that played...
      assert {:ok, song} = Rooms.previous_song(reload(room))
      assert song.id == first.id

      # ...and next returns to the one we came from, even after the pruning.
      assert {:ok, song} = Rooms.next_song(reload(room))
      assert song.id == second.id
    end

    test "start_song/2 starts a new branch and clears the forward history" do
      room = room_fixture(user_scope_fixture())
      first = room_song_fixture(room, %{title: "First", youtube_id: "vid-1"})
      second = room_song_fixture(room, %{title: "Second", youtube_id: "vid-2"})
      third = room_song_fixture(room, %{title: "Third", youtube_id: "vid-3"})

      assert {:ok, _} = Rooms.start_song(room, second.id)
      assert {:ok, _} = Rooms.previous_song(reload(room))
      assert reload(room).forward_history == [second.id]

      assert {:ok, _} = Rooms.start_song(reload(room), third.id)
      assert reload(room).forward_history == []
      assert reload(room).current_song_id == third.id
      assert Rooms.current_song(reload(room)).id == third.id
      assert reload(room).play_history |> hd() == first.id
    end

    test "set_playing/2, set_shuffle/2, set_discover/2 and set_loop_song/2 store room state" do
      room = room_fixture(user_scope_fixture())

      refute room.is_playing
      assert {:ok, room} = Rooms.set_playing(room, true)
      assert room.is_playing

      refute room.shuffle
      assert {:ok, room} = Rooms.set_shuffle(room, true)
      assert room.shuffle

      assert {:ok, room} = Rooms.set_discover(room, true)
      assert room.discover

      refute room.loop_song
      assert {:ok, room} = Rooms.set_loop_song(room, true)
      assert room.loop_song
    end
  end

  defp reload(room), do: Rooms.get_room_by_slug!(room.slug)

  defp youtube_item(video_id, title, channel_id \\ "chan-default") do
    %{
      "id" => %{"videoId" => video_id},
      "snippet" => %{
        "title" => title,
        "channelId" => channel_id,
        "thumbnails" => %{"default" => %{"url" => "https://example.com/#{video_id}.jpg"}}
      }
    }
  end

  defp stub_youtube(search_items, channel_titles, subscribers \\ %{}) do
    Req.Test.stub(Beamjam.YouTube, fn conn ->
      case conn.request_path do
        "/youtube/v3/videos" ->
          items =
            for {id, channel} <- channel_titles do
              %{"id" => id, "snippet" => %{"channelTitle" => channel}}
            end

          Req.Test.json(conn, %{"items" => items})

        "/youtube/v3/channels" ->
          items =
            for {id, count} <- subscribers do
              %{"id" => id, "statistics" => %{"subscriberCount" => to_string(count)}}
            end

          Req.Test.json(conn, %{"items" => items})

        _search ->
          Req.Test.json(conn, %{"items" => search_items})
      end
    end)
  end

  defp stub_music_brainz(tags) do
    Req.Test.stub(Beamjam.MusicBrainz, fn conn ->
      Req.Test.json(conn, %{"artists" => [%{"tags" => tags}]})
    end)
  end
end
