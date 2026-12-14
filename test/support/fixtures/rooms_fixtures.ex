defmodule Beamjam.RoomsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Beamjam.Rooms` context.
  """

  @doc """
  Generate a room owned by the user in the given scope.
  """
  def room_fixture(scope, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{name: "some name"})

    {:ok, room} = Beamjam.Rooms.create_room(scope, attrs)
    room
  end

  @doc """
  Generate a room song in the queue of the given room.
  """
  def room_song_fixture(room, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        youtube_id: "dQw4w9WgXcQ",
        title: "some title",
        thumbnail_url: "https://example.com/thumbnail.jpg"
      })

    {:ok, room_song} = Beamjam.Rooms.add_song(room, attrs)
    room_song
  end
end
