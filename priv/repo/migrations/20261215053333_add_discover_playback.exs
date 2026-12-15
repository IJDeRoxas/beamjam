defmodule Beamjam.Repo.Migrations.AddDiscoverPlayback do
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :discover_session, :integer, null: false, default: 0
    end

    alter table(:room_songs) do
      # Songs picked by Discover are played but never shown in the queue.
      add :discovered, :boolean, null: false, default: false
      # The discover session that picked the song: repeats are only avoided
      # within a session, so old discoveries become playable again after it ends.
      add :discover_session, :integer
    end

    create index(:room_songs, [:room_id, :discovered])
  end
end
