defmodule BeamjamWeb.RoomLiveTest do
  use BeamjamWeb.ConnCase

  import Phoenix.LiveViewTest
  import Beamjam.AccountsFixtures, only: [user_scope_fixture: 0]
  import Beamjam.RoomsFixtures

  alias Beamjam.Rooms

  setup :register_and_log_in_user

  defp create_room(%{scope: scope}) do
    %{room: room_fixture(scope)}
  end

  defp youtube_item(video_id, title) do
    %{
      "id" => %{"videoId" => video_id},
      "snippet" => %{
        "title" => title,
        "thumbnails" => %{"default" => %{"url" => "https://example.com/#{video_id}.jpg"}}
      }
    }
  end

  describe "Index" do
    setup [:create_room]

    test "lists rooms", %{conn: conn, room: room} do
      {:ok, _index_live, html} = live(conn, ~p"/rooms")

      assert html =~ "Rooms"
      assert html =~ room.name
      assert html =~ "New room"
    end

    test "filters rooms through URL params", %{conn: conn, room: room} do
      query =
        Plug.Conn.Query.encode(%{
          "filters" => %{"0" => %{"field" => "name", "op" => "ilike_and", "value" => "no match"}}
        })

      {:ok, _index_live, html} = live(conn, "/rooms?" <> query)

      refute html =~ room.name
      assert html =~ "No rooms match your filters."
    end

    test "sorts rooms through URL params", %{conn: conn, room: room, scope: scope} do
      _other = room_fixture(scope, %{name: "Aardvark"})

      {:ok, _index_live, html} =
        live(conn, "/rooms?order_by[]=name&order_directions[]=asc")

      assert elem(:binary.match(html, "Aardvark"), 0) <
               elem(:binary.match(html, room.name), 0)
    end

    test "redirects to log in when not authenticated" do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(build_conn(), ~p"/rooms")
    end

    test "only lists rooms owned by the logged in user", %{conn: conn, room: room} do
      other_scope = user_scope_fixture()
      other_room = room_fixture(other_scope, %{name: "Someone else's room"})

      {:ok, _index_live, html} = live(conn, ~p"/rooms")

      assert html =~ room.name
      refute html =~ other_room.name
    end

    test "deletes a room", %{conn: conn, room: room} do
      {:ok, index_live, _html} = live(conn, ~p"/rooms")

      assert has_element?(index_live, "#delete-room-#{room.id}")

      index_live
      |> element("#delete-room-#{room.id}")
      |> render_click()

      assert render(index_live) =~ "Room deleted."
      refute has_element?(index_live, "#delete-room-#{room.id}")
      assert_raise Ecto.NoResultsError, fn -> Rooms.get_room_by_slug!(room.slug) end
    end
  end

  describe "Show" do
    setup [:create_room]

    test "is public: visitors that are not logged in can watch", %{room: room} do
      {:ok, _show_live, html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      assert html =~ room.name
      assert html =~ "Search songs"
      assert html =~ "Nothing queued yet"
      refute html =~ "youtube-shield"
    end

    test "renders social preview metadata for shared links", %{room: room} do
      song = room_song_fixture(room, %{title: "First song"})
      base_url = BeamjamWeb.Endpoint.url()

      html = build_conn() |> get(~p"/rooms/#{room.slug}") |> html_response(200)

      assert html =~ ~s(property="og:title" content="#{room.name}")
      assert html =~ ~s(property="og:image" content="#{song.thumbnail_url}")
      assert html =~ ~s(property="og:url" content="#{base_url}/rooms/#{room.slug}")
      assert html =~ "Now playing &quot;First song&quot;"
    end

    test "falls back to the branded preview image when nothing is playing", %{room: room} do
      html = build_conn() |> get(~p"/rooms/#{room.slug}") |> html_response(200)

      assert html =~
               ~s(property="og:image" content="#{BeamjamWeb.Endpoint.url()}/images/og-image.png")

      assert html =~ ~s(property="og:title" content="#{room.name}")
    end

    test "renders the per-viewer blinds control for everyone", %{room: room} do
      {:ok, show_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      assert has_element?(show_live, "#blinds-toggle[aria-pressed='false']")
      assert has_element?(show_live, "#blinds-overlay .blinds-slat")
    end

    test "owner sees the edit link", %{conn: conn, room: room} do
      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      assert has_element?(show_live, "a[href='/rooms/#{room.slug}/edit']")
    end

    test "non-owner does not see the edit link", %{room: room} do
      {:ok, show_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      refute has_element?(show_live, "a[href='/rooms/#{room.slug}/edit']")
    end

    test "only the host sees the host settings", %{conn: conn, room: room} do
      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      assert has_element?(show_live, "#host-settings")
      assert has_element?(show_live, "#dj-mode-button[aria-pressed='false']")
      assert has_element?(show_live, "#sync-button")

      {:ok, guest_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")
      refute has_element?(guest_live, "#host-settings")
      refute has_element?(guest_live, "#dj-mode-button")
      refute has_element?(guest_live, "#sync-button")
    end

    test "the host toggles DJ mode", %{conn: conn, room: room} do
      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live |> element("#dj-mode-button") |> render_click()

      assert has_element?(show_live, "#dj-mode-button[aria-pressed='true']")
      assert has_element?(show_live, "#dj-mode-badge")
      refute has_element?(show_live, "#youtube-shield")
      assert Rooms.get_room_by_slug!(room.slug).dj_mode
    end

    test "DJ mode blocks guests from changing the queue", %{room: room} do
      song = room_song_fixture(room)
      {:ok, _room} = Rooms.set_dj_mode(room, true)

      {:ok, show_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      refute has_element?(show_live, "#dj-mode-badge")
      assert has_element?(show_live, "#search-panel-locked")
      refute has_element?(show_live, "#search-panel")
      assert has_element?(show_live, "#youtube-shield")

      show_live
      |> render_hook("add_song", %{"youtube_id" => "new-vid", "title" => "New song"})

      show_live |> render_hook("remove_song", %{"song_id" => song.id})
      show_live |> render_hook("next", %{})

      assert render(show_live) =~ "DJ mode is on"
      assert Enum.map(Rooms.list_playlist(room), & &1.id) == [song.id]
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == song.id
    end

    test "DJ mode blocks guests from pausing or resuming", %{room: room} do
      _song = room_song_fixture(room)
      {:ok, _room} = Rooms.set_dj_mode(room, true)
      {:ok, _room} = Rooms.set_playing(room, true)

      {:ok, show_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      show_live |> render_hook("toggle_playback", %{})
      assert Rooms.get_room_by_slug!(room.slug).is_playing

      show_live |> render_hook("playback", %{"playing" => false})
      assert Rooms.get_room_by_slug!(room.slug).is_playing
      assert_push_event(show_live, "player:apply", %{playing: true})
    end

    test "clicking a queued song plays it", %{conn: conn, room: room} do
      first = room_song_fixture(room, %{title: "First song"})
      second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == first.id

      show_live |> element("#play-song-#{second.id}") |> render_click()

      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == second.id
      assert Rooms.get_room_by_slug!(room.slug).is_playing
      second_id = second.id
      assert_push_event(show_live, "player:load", %{song_id: ^second_id})
    end

    test "shares the room link in a modal", %{conn: conn, room: room} do
      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      refute has_element?(show_live, "#share-modal")

      html = show_live |> element("#share-room-button") |> render_click()

      assert has_element?(show_live, "#share-modal")
      assert has_element?(show_live, "#share-url[value*='#{room.slug}']")
      assert has_element?(show_live, "#copy-share-url")
      assert html =~ "Anyone with the link"

      show_live |> element("#close-share-modal") |> render_click()
      refute has_element?(show_live, "#share-modal")
    end

    test "searches YouTube, paginates and adds a song to the queue", %{
      conn: conn,
      room: room
    } do
      test_pid = self()

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        send(test_pid, {:youtube_request, conn.query_params["pageToken"]})

        case conn.query_params["pageToken"] do
          nil ->
            Req.Test.json(conn, %{
              "items" => [youtube_item("vid-1", "First song")],
              "nextPageToken" => "page-2"
            })

          "page-2" ->
            Req.Test.json(conn, %{"items" => [youtube_item("vid-2", "Second song")]})
        end
      end)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      Req.Test.allow(Beamjam.YouTube, self(), show_live.pid)

      html =
        show_live
        |> form("#song-search-form", search: %{query: "lofi"})
        |> render_change()

      assert html =~ "First song"
      assert has_element?(show_live, "#search-next")

      show_live |> element("#search-next") |> render_click()
      assert render(show_live) =~ "Second song"

      show_live |> element("#add-song-vid-2") |> render_click()
      assert has_element?(show_live, "#queue", "Second song")
      assert [%{title: "Second song"}] = Rooms.list_playlist(room)
    end

    test "highlights the current song and advances to the next one", %{
      conn: conn,
      room: room
    } do
      first = room_song_fixture(room, %{title: "First song"})
      second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      assert has_element?(show_live, "#queue li[data-current]", "First song")

      show_live |> element("#next-button") |> render_click()

      assert has_element?(show_live, "#queue li[data-current]", "Second song")
      # The whole playlist stays visible.
      assert has_element?(show_live, "#queue", "First song")
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == second.id
      refute first.id == second.id
    end

    test "reorders the queue", %{conn: conn, room: room} do
      first = room_song_fixture(room, %{title: "First song"})
      second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live
      |> render_hook("reorder_queue", %{"song_ids" => [second.id, first.id]})

      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["Second song", "First song"]
    end

    test "stores the playback position pushed by the player", %{conn: conn, room: room} do
      song = room_song_fixture(room)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live
      |> render_hook("playback_position", %{"song_id" => song.id, "seconds" => 12.7})

      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).playback_seconds == 12
    end

    test "resumes a song at its saved position", %{conn: conn, room: room} do
      song = room_song_fixture(room)
      {:ok, _song} = Rooms.save_song_position(room, song.id, 42)

      {:ok, _show_live, html} = live(conn, ~p"/rooms/#{room.slug}")

      assert html =~ ~s(data-position="42")
    end

    test "estimates the current position when the room is playing", %{conn: conn, room: room} do
      song = room_song_fixture(room)
      {:ok, _room} = Rooms.set_playing(Rooms.get_room_by_slug!(room.slug), true)
      {:ok, saved} = Rooms.save_song_position(room, song.id, 42)

      saved
      |> Ecto.Changeset.change(
        position_updated_at:
          DateTime.utc_now() |> DateTime.add(-10, :second) |> DateTime.truncate(:second)
      )
      |> Beamjam.Repo.update!()

      {:ok, _show_live, html} = live(conn, ~p"/rooms/#{room.slug}")

      assert [position] = Regex.run(~r/data-position="(\d+)"/, html, capture: :all_but_first)
      assert String.to_integer(position) in 52..54
    end

    test "only the leader stores the playback position", %{conn: conn, room: room} do
      song = room_song_fixture(room)

      {:ok, _leader_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      {:ok, visitor_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      visitor_live
      |> render_hook("playback_position", %{"song_id" => song.id, "seconds" => 99})

      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).playback_seconds == 0
    end

    test "broadcasts the leader's playback ticks to the other listeners", %{
      conn: conn,
      room: room
    } do
      song = room_song_fixture(room)
      song_id = song.id

      {:ok, leader_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      {:ok, visitor_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      leader_live
      |> render_hook("playback_tick", %{"song_id" => song.id, "seconds" => 12.7})

      assert_push_event(visitor_live, "player:sync", %{song_id: ^song_id, position: 12.7})
    end

    test "ignores playback ticks from listeners that are not the leader", %{
      conn: conn,
      room: room
    } do
      song = room_song_fixture(room)

      {:ok, _leader_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      {:ok, visitor_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      visitor_live
      |> render_hook("playback_tick", %{"song_id" => song.id, "seconds" => 5})

      refute_push_event(visitor_live, "player:sync", %{})
    end

    test "the sync button jumps every listener to the same timestamp", %{
      conn: conn,
      room: room
    } do
      song = room_song_fixture(room)
      {:ok, _song} = Rooms.save_song_position(room, song.id, 42)
      song_id = song.id

      {:ok, leader_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      {:ok, visitor_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      leader_live |> element("#sync-button") |> render_click()

      assert_push_event(visitor_live, "player:resync", %{
        song_id: ^song_id,
        position: 42,
        playing: false
      })

      # The clicker is resynced too, not just the other listeners.
      assert_push_event(leader_live, "player:resync", %{song_id: ^song_id, position: 42})
    end

    test "guests cannot resync the room", %{room: room} do
      song = room_song_fixture(room)
      {:ok, _song} = Rooms.save_song_position(room, song.id, 42)

      {:ok, guest_live, _html} = live(build_conn(), ~p"/rooms/#{room.slug}")

      guest_live |> render_hook("sync_players", %{})

      refute_push_event(guest_live, "player:resync", %{})
    end

    test "tracks listeners and elects the first one as leader", %{conn: conn, room: room} do
      room_song_fixture(room)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live |> render_hook("listener_sync", %{})
      assert_push_event(show_live, "listeners", %{count: 1, leader: true})
      assert has_element?(show_live, "#listener-count", "1 listener")
    end

    test "removes a song from the queue", %{conn: conn, room: room} do
      song = room_song_fixture(room, %{title: "First song"})
      _second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      assert has_element?(show_live, "#queue", "First song")

      show_live |> element("#remove-song-#{song.id}") |> render_click()

      refute has_element?(show_live, "#queue", "First song")
      assert Enum.map(Rooms.list_playlist(room), & &1.title) == ["Second song"]
    end

    test "toggles shuffle, loop and discover room-wide", %{conn: conn, room: room} do
      room_song_fixture(room)

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        Req.Test.json(conn, %{"items" => []})
      end)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      Req.Test.allow(Beamjam.YouTube, self(), show_live.pid)

      show_live |> element("#shuffle-button") |> render_click()
      assert has_element?(show_live, "#shuffle-button[aria-pressed='true']")
      assert Rooms.get_room_by_slug!(room.slug).shuffle

      show_live |> element("#loop-button") |> render_click()
      assert has_element?(show_live, "#loop-button[aria-pressed='true']")
      assert Rooms.get_room_by_slug!(room.slug).loop_song

      assert has_element?(show_live, "#discover-info-text", "Discover is off")

      show_live |> element("#discover-button") |> render_click()
      assert has_element?(show_live, "#discover-button[aria-pressed='true']")
      assert Rooms.get_room_by_slug!(room.slug).discover
      assert has_element?(show_live, "#discover-badge")
      assert has_element?(show_live, "#discover-info-text", "Discover is on")
    end

    test "keeps playing Discover songs when the queue runs out without queueing them",
         %{conn: conn, room: room} do
      queued = room_song_fixture(room, %{title: "Artist - First", youtube_id: "vid-1"})
      {:ok, _room} = Rooms.set_discover(room, true)

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        case conn.request_path do
          "/youtube/v3/videos" ->
            Req.Test.json(conn, %{
              "items" => [%{"id" => "vid-1", "snippet" => %{"channelTitle" => "Artist"}}]
            })

          _search ->
            Req.Test.json(conn, %{"items" => [youtube_item("vid-2", "Artist - Similar")]})
        end
      end)

      Req.Test.stub(Beamjam.MusicBrainz, fn conn ->
        Req.Test.json(conn, %{"artists" => []})
      end)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      Req.Test.allow(Beamjam.YouTube, self(), show_live.pid)
      Req.Test.allow(Beamjam.MusicBrainz, self(), show_live.pid)

      show_live |> render_hook("song_ended", %{"song_id" => queued.id})

      assert has_element?(show_live, "#now-playing-title", "Artist - Similar")
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).discovered

      # The Discover song plays, but the queue still only has the original.
      assert Enum.map(Rooms.list_playlist(room), & &1.youtube_id) == ["vid-1"]
      assert has_element?(show_live, "#queue", "Artist - First")
      refute has_element?(show_live, "#queue", "Artist - Similar")
    end

    test "clicking next keeps playing Discover songs once the queue is exhausted",
         %{conn: conn, room: room} do
      queued = room_song_fixture(room, %{title: "Artist - First", youtube_id: "vid-1"})
      {:ok, _room} = Rooms.set_discover(room, true)

      Req.Test.stub(Beamjam.YouTube, fn conn ->
        case conn.request_path do
          "/youtube/v3/videos" ->
            Req.Test.json(conn, %{
              "items" => [%{"id" => "vid-1", "snippet" => %{"channelTitle" => "Artist"}}]
            })

          _search ->
            Req.Test.json(conn, %{
              "items" => [
                youtube_item("vid-2", "Artist - Similar one"),
                youtube_item("vid-3", "Artist - Similar two")
              ]
            })
        end
      end)

      Req.Test.stub(Beamjam.MusicBrainz, fn conn ->
        Req.Test.json(conn, %{"artists" => []})
      end)

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")
      Req.Test.allow(Beamjam.YouTube, self(), show_live.pid)
      Req.Test.allow(Beamjam.MusicBrainz, self(), show_live.pid)

      show_live |> render_hook("song_ended", %{"song_id" => queued.id})
      assert has_element?(show_live, "#now-playing-title", "Artist - Similar one")

      show_live |> element("#next-button") |> render_click()
      assert has_element?(show_live, "#now-playing-title", "Artist - Similar two")
      assert Enum.map(Rooms.list_playlist(room), & &1.youtube_id) == ["vid-1"]
    end

    test "advances automatically when a song ends", %{conn: conn, room: room} do
      first = room_song_fixture(room, %{title: "First song"})
      second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live |> render_hook("song_ended", %{"song_id" => first.id})
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == second.id
      assert has_element?(show_live, "#now-playing-title", "Second song")

      # A duplicate end event from another viewer must not skip the next song.
      show_live |> render_hook("song_ended", %{"song_id" => first.id})
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == second.id

      # The queue loops: ending the last song goes back to the first one.
      show_live |> render_hook("song_ended", %{"song_id" => second.id})
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == first.id
      assert has_element?(show_live, "#now-playing-title", "First song")
    end

    test "previous button replays the last played song", %{conn: conn, room: room} do
      first = room_song_fixture(room, %{title: "First song"})
      second = room_song_fixture(room, %{title: "Second song"})

      {:ok, show_live, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live |> render_hook("song_ended", %{"song_id" => first.id})
      assert has_element?(show_live, "#now-playing-title", "Second song")

      show_live |> element("#previous-button") |> render_click()
      assert has_element?(show_live, "#now-playing-title", "First song")
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == first.id

      # Next walks the same list forward again.
      show_live |> element("#next-button") |> render_click()
      assert has_element?(show_live, "#now-playing-title", "Second song")
      assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).id == second.id
    end

    test "syncs playback state across viewers", %{conn: conn, room: room} do
      room_song_fixture(room)

      {:ok, show_live_1, _html} = live(conn, ~p"/rooms/#{room.slug}")
      {:ok, show_live_2, _html} = live(conn, ~p"/rooms/#{room.slug}")

      show_live_1 |> render_hook("playback", %{"playing" => true})

      assert_push_event(show_live_2, "player:apply", %{playing: true})
      assert Rooms.get_room_by_slug!(room.slug).is_playing

      # The play/pause button flips the room and reaches every viewer.
      show_live_1 |> element("#play-pause-button") |> render_click()
      assert_push_event(show_live_2, "player:apply", %{playing: false})
      refute Rooms.get_room_by_slug!(room.slug).is_playing
      assert has_element?(show_live_1, "#play-pause-button[aria-label='Play']")

      show_live_1 |> element("#play-pause-button") |> render_click()
      assert_push_event(show_live_2, "player:apply", %{playing: true})
      assert Rooms.get_room_by_slug!(room.slug).is_playing
      assert has_element?(show_live_1, "#play-pause-button[aria-label='Pause']")
    end
  end

  describe "Form" do
    setup [:create_room]

    test "creates a room", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/rooms/new")

      assert {:ok, show_live, html} =
               form_live
               |> form("#room-form", room: %{name: "Chill vibes"})
               |> render_submit()
               |> follow_redirect(conn, ~p"/rooms/chill-vibes")

      assert html =~ "Room created successfully"
      assert render(show_live) =~ "Chill vibes"
    end

    test "validates the room form", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/rooms/new")

      html =
        form_live
        |> form("#room-form", room: %{name: ""})
        |> render_change()

      assert html =~ "can&#39;t be blank"
    end

    test "owner can edit a room", %{conn: conn, room: room} do
      {:ok, form_live, _html} = live(conn, ~p"/rooms/#{room.slug}/edit")

      assert {:ok, _show_live, html} =
               form_live
               |> form("#room-form", room: %{name: "Renamed room"})
               |> render_submit()
               |> follow_redirect(conn, ~p"/rooms/renamed-room")

      assert html =~ "Room updated successfully"
    end

    test "non-owner cannot edit a room", %{room: room} do
      other_user = Beamjam.AccountsFixtures.user_fixture()
      conn = log_in_user(build_conn(), other_user)

      assert {:error, {:live_redirect, %{to: "/rooms"}}} =
               live(conn, ~p"/rooms/#{room.slug}/edit")
    end
  end
end
