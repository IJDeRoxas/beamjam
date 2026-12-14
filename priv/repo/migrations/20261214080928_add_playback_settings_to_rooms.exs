defmodule Beamjam.Repo.Migrations.AddPlaybackSettingsToRooms do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :autoplay, :boolean, null: false, default: false
      add :loop_queue, :boolean, null: false, default: false
    end
  end
end
