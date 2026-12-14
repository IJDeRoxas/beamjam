defmodule BeamjamWeb.RoomPositionController do
  use BeamjamWeb, :controller

  alias Beamjam.Rooms

  @doc """
  Stores the current playback timestamp of a room song.

  The player calls this with `navigator.sendBeacon/2` when the page is hidden
  or unloaded, since the LiveView socket can no longer deliver events then.
  """
  def create(conn, %{"slug" => slug, "song_id" => song_id, "seconds" => seconds}) do
    with {seconds, ""} <- Integer.parse(to_string(seconds)),
         %Rooms.Room{} = room <- Rooms.get_room_by_slug(slug),
         {:ok, _song} <- Rooms.save_song_position(room, song_id, seconds) do
      send_resp(conn, 204, "")
    else
      _ -> send_resp(conn, 400, "")
    end
  end

  def create(conn, _params), do: send_resp(conn, 400, "")
end
