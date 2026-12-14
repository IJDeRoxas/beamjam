defmodule Beamjam.Rooms.RoomSong do
  use Ecto.Schema
  import Ecto.Changeset

  schema "room_songs" do
    field :youtube_id, :string
    field :title, :string
    field :thumbnail_url, :string
    field :position, :integer, default: 0
    field :playback_seconds, :integer, default: 0
    field :played_at, :utc_datetime

    belongs_to :room, Beamjam.Rooms.Room

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(room_song, attrs) do
    room_song
    |> cast(attrs, [:youtube_id, :title, :thumbnail_url, :position, :played_at])
    |> validate_required([:youtube_id, :title, :position])
  end
end
