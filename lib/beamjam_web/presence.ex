defmodule BeamjamWeb.Presence do
  @moduledoc """
  Tracks who is currently listening in each room.

  Presence is used to avoid every viewer overwriting the saved playback
  position: only the first listener (the leader) persists the timestamp
  regularly, and the position is stored when the last listener leaves.
  """
  use Phoenix.Presence,
    otp_app: :beamjam,
    pubsub_server: Beamjam.PubSub

  @doc """
  Returns the presence topic for a room.
  """
  def room_topic(room_id), do: "room:#{room_id}:listeners"
end
