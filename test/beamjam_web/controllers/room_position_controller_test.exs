defmodule BeamjamWeb.RoomPositionControllerTest do
  use BeamjamWeb.ConnCase

  import Beamjam.AccountsFixtures, only: [user_scope_fixture: 0]
  import Beamjam.RoomsFixtures

  alias Beamjam.Rooms

  setup do
    scope = user_scope_fixture()
    %{room: room_fixture(scope)}
  end

  test "stores the playback position posted by the player", %{room: room} do
    song = room_song_fixture(room)

    conn =
      post(build_conn(), ~p"/rooms/#{room.slug}/position", song_id: song.id, seconds: 37)

    assert conn.status == 204
    assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).playback_seconds == 37
  end

  test "returns 400 for unknown songs or rooms", %{room: room} do
    assert post(build_conn(), ~p"/rooms/#{room.slug}/position", song_id: 0, seconds: 1).status ==
             400

    assert post(build_conn(), ~p"/rooms/nope/position", song_id: 1, seconds: 1).status == 400
  end

  test "only stores the position when the last listener closes the page", %{room: room} do
    song = room_song_fixture(room)
    topic = BeamjamWeb.Presence.room_topic(room.id)

    {:ok, _} = BeamjamWeb.Presence.track(self(), topic, "another-listener", %{joined_at: 1})

    conn =
      post(build_conn(), ~p"/rooms/#{room.slug}/position",
        song_id: song.id,
        seconds: 55,
        token: "closing-listener"
      )

    assert conn.status == 204
    assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).playback_seconds == 0

    {:ok, _} = BeamjamWeb.Presence.track(self(), topic, "closing-listener", %{joined_at: 2})
    :ok = BeamjamWeb.Presence.untrack(self(), topic, "another-listener")

    conn =
      post(build_conn(), ~p"/rooms/#{room.slug}/position",
        song_id: song.id,
        seconds: 55,
        token: "closing-listener"
      )

    assert conn.status == 204
    assert Rooms.current_song(Rooms.get_room_by_slug!(room.slug)).playback_seconds == 55
  end
end
