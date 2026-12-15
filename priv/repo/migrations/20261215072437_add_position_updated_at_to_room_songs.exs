defmodule Beamjam.Repo.Migrations.AddPositionUpdatedAtToRoomSongs do
  use Ecto.Migration

  def change do
    alter table(:room_songs) do
      add :position_updated_at, :utc_datetime
    end
  end
end
