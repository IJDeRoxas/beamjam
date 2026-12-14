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
end
