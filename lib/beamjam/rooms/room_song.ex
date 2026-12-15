defmodule Beamjam.Rooms.RoomSong do
  use Ecto.Schema
  import Ecto.Changeset

  schema "room_songs" do
    field :youtube_id, :string
    field :title, :string
    field :thumbnail_url, :string
    field :position, :integer, default: 0
    field :playback_seconds, :integer, default: 0
    # When playback_seconds was last stored, so the current position can be
    # estimated while the song keeps playing.
    field :position_updated_at, :utc_datetime
    field :played_at, :utc_datetime
    # Set for songs picked by Discover: they play but stay out of the queue.
    field :discovered, :boolean, default: false
    field :discover_session, :integer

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
