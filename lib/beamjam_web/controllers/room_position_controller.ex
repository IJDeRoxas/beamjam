defmodule BeamjamWeb.RoomPositionController do
  use BeamjamWeb, :controller

  alias Beamjam.Rooms
  alias BeamjamWeb.Presence

  @doc """
  Stores the current playback timestamp of a room song.

  The player calls this with `navigator.sendBeacon/2` when the page is hidden
  or unloaded, since the LiveView socket can no longer deliver events then.
  The position is only stored when the sender is the last listener in the
  room; while others are still listening the leader keeps saving it.
  """
  def create(conn, %{"slug" => slug, "song_id" => song_id, "seconds" => seconds} = params) do
    with {seconds, ""} <- Integer.parse(to_string(seconds)),
         %Rooms.Room{} = room <- Rooms.get_room_by_slug(slug) do
      if last_listener?(room, params["token"]) do
        case Rooms.save_song_position(room, song_id, seconds) do
          {:ok, _song} -> send_resp(conn, 204, "")
          {:error, _reason} -> send_resp(conn, 400, "")
        end
      else
        send_resp(conn, 204, "")
      end
    else
      _ -> send_resp(conn, 400, "")
    end
  end

  def create(conn, _params), do: send_resp(conn, 400, "")

  defp last_listener?(room, token) do
    room.id
    |> Presence.room_topic()
    |> Presence.list()
    |> Map.keys()
    |> Enum.reject(&(&1 == token))
    |> Enum.empty?()
  end
end
