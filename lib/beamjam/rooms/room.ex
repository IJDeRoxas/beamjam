defmodule Beamjam.Rooms.Room do
  use Ecto.Schema
  use Flop.Schema
  import Ecto.Changeset

  @flop_options [
    filterable: [:name, :slug],
    sortable: [:name, :slug, :inserted_at],
    default_limit: 10
  ]

  schema "rooms" do
    field :name, :string
    field :slug, :string
    field :is_playing, :boolean, default: false
    field :shuffle, :boolean, default: false
    field :discover, :boolean, default: false
    field :loop_song, :boolean, default: false
    field :discover_session, :integer, default: 0
    field :dj_mode, :boolean, default: false
    field :current_song_id, :integer
    field :play_history, {:array, :integer}, default: []
    field :forward_history, {:array, :integer}, default: []

    belongs_to :user, Beamjam.Accounts.User
    has_many :room_songs, Beamjam.Rooms.RoomSong

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(room, attrs) do
    room
    |> cast(attrs, [:name, :slug])
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
    |> validate_format(:slug, ~r/^[a-z0-9-]+$/,
      message: "must be lowercase letters, numbers and dashes"
    )
    |> unique_constraint(:slug)
  end

  @doc """
  Changeset used for syncing the playback state of a room.
  """
  def playback_changeset(room, attrs) do
    room
    |> cast(attrs, [:is_playing, :shuffle, :discover, :loop_song, :dj_mode, :current_song_id])
    |> validate_required([:is_playing])
  end
end
