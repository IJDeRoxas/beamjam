defmodule Beamjam.Repo.Migrations.CreateRooms do
  use Ecto.Migration

  def change do
    create table(:rooms) do
      add :name, :string, null: false
      add :slug, :string, null: false
      add :is_playing, :boolean, null: false, default: false
      add :user_id, references(:users, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create index(:rooms, [:user_id])
    create unique_index(:rooms, [:slug])
  end
end
