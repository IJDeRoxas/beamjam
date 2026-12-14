defmodule Beamjam.Repo.Migrations.AddPlaylistStateToRooms do
  use Ecto.Migration

  def up do
    alter table(:rooms) do
      add :current_song_id, :integer
      add :shuffle, :boolean, null: false, default: false
      add :discover, :boolean, null: false, default: false
    end

    # Point each room at the song it was about to play.
    execute("""
    UPDATE rooms
    SET current_song_id = (
      SELECT id FROM room_songs
      WHERE room_songs.room_id = rooms.id AND room_songs.played_at IS NULL
      ORDER BY position ASC, id ASC
      LIMIT 1
    )
    """)

    alter table(:rooms) do
      remove :autoplay
      remove :loop_queue
    end
  end

  def down do
    alter table(:rooms) do
      add :autoplay, :boolean, null: false, default: false
      add :loop_queue, :boolean, null: false, default: false
      remove :current_song_id
      remove :shuffle
      remove :discover
    end
  end
end
