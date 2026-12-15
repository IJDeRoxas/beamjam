defmodule Beamjam.Repo.Migrations.AddLoopSongToRooms do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :loop_song, :boolean, null: false, default: false
    end
  end
end
