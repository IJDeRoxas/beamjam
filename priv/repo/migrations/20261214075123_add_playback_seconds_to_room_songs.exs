defmodule Beamjam.Repo.Migrations.AddPlaybackSecondsToRoomSongs do
  use Ecto.Migration

  def change do
    alter table(:room_songs) do
      add :playback_seconds, :integer, null: false, default: 0
    end
  end
end
