defmodule Beamjam.Repo.Migrations.CreateRoomSongs do
  use Ecto.Migration

  def change do
    create table(:room_songs) do
      add :youtube_id, :string, null: false
      add :title, :string, null: false
      add :thumbnail_url, :string
      add :position, :integer, null: false, default: 0
      add :played_at, :utc_datetime
      add :room_id, references(:rooms, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create index(:room_songs, [:room_id])
    create index(:room_songs, [:room_id, :position])
  end
end
