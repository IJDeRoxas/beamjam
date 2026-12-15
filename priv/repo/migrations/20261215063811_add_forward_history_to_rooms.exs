defmodule Beamjam.Repo.Migrations.AddForwardHistoryToRooms do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      # Song ids left behind by the previous button, most recent first. Lets
      # next walk the same list forward again.
      add :forward_history, {:array, :integer}, null: false, default: []
    end
  end
end
