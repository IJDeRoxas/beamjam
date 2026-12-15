defmodule Beamjam.Repo.Migrations.AddDjModeToRooms do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :dj_mode, :boolean, null: false, default: false
    end
  end
end
