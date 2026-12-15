defmodule Beamjam.Repo.Migrations.AddPlayHistoryToRooms do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      # Song ids played before the current one, most recent first. Lets the
      # previous button walk back further than one song.
      add :play_history, {:array, :integer}, null: false, default: []
    end
  end
end
