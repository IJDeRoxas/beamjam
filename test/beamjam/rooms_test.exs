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

    test "discover_songs/1 appends similar songs and skips known ones" do
      room = room_fixture(user_scope_fixture())
      current = room_song_fixture(room, %{title: "Some song", youtube_id: "vid-1"})

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        Req.Test.json(conn, %{
          "items" => [
            youtube_item("vid-1", "Already here"),
            youtube_item("vid-2", "Similar one"),
            youtube_item("vid-3", "Similar two")
          ]
        })
      end)

      assert {:ok, 2} = Rooms.discover_songs(room)
      assert Enum.map(Rooms.list_playlist(room), & &1.youtube_id) == ["vid-1", "vid-2", "vid-3"]
      assert Rooms.current_song(reload(room)).id == current.id
    end

    test "maybe_discover/1 only tops up when discover is on and the queue is low" do
      room = room_fixture(user_scope_fixture())
      room_song_fixture(room)

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        Req.Test.json(conn, %{"items" => [youtube_item("vid-9", "Found")]})
      end)

      assert {:ok, 0} = Rooms.maybe_discover(room)

      {:ok, _room} = Rooms.set_discover(room, true)
      assert {:ok, 1} = Rooms.maybe_discover(reload(room))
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
      assert Rooms.current_song(reload(room)).playback_seconds == 42

      assert {:error, :not_found} = Rooms.save_song_position(room, 0, 42)
    end

    test "set_playing/2, set_shuffle/2 and set_discover/2 store room state" do
      room = room_fixture(user_scope_fixture())

      refute room.is_playing
      assert {:ok, room} = Rooms.set_playing(room, true)
      assert room.is_playing

      refute room.shuffle
      assert {:ok, room} = Rooms.set_shuffle(room, true)
      assert room.shuffle

      assert {:ok, room} = Rooms.set_discover(room, true)
      assert room.discover
    end
  end

  defp reload(room), do: Rooms.get_room_by_slug!(room.slug)

  defp youtube_item(video_id, title) do
    %{
      "id" => %{"videoId" => video_id},
      "snippet" => %{
        "title" => title,
        "thumbnails" => %{"default" => %{"url" => "https://example.com/#{video_id}.jpg"}}
      }
    }
  end
end
