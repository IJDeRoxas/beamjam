defmodule Beamjam.Discovery do
  @moduledoc """
  Builds Discover search queries from a room's queue and normalizes song
  titles so the same song is not picked twice.

  The queue only stores YouTube titles, so artists are inferred from the
  channel that uploaded each video, falling back to the title itself, and a
  genre is looked up for one of the artists on MusicBrainz.
  """

  alias Beamjam.MusicBrainz
  alias Beamjam.YouTube

  @max_artists 4
  @query_artists 2

  @doc """
  Builds up to `count` YouTube search queries from the songs in `songs` (the
  room queue).

  The artists heard most often in the queue drive the queries, with a genre
  tag from MusicBrainz when one is available. Each query picks a different
  subset of artists so retries do not repeat the same search. Falls back to
  the title of the last song when no artist can be inferred.
  """
  def queries(songs, count \\ 3) when is_list(songs) do
    case taste_artists(songs) do
      [] ->
        List.duplicate(fallback_query(songs), count)

      artists ->
        genre = artists |> hd() |> MusicBrainz.genre_for()

        1..count
        |> Enum.map(fn _attempt ->
          chosen =
            artists
            |> Enum.take(@max_artists)
            |> Enum.shuffle()
            |> Enum.take(@query_artists)

          [Enum.map_join(chosen, " ", &quote_artist/1), genre]
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.join(" ")
        end)
        |> Enum.uniq()
    end
  end

  @doc """
  Ranks a search result by how well it fits a room.

  Official videos and lyric videos come first, regular uploads next, and
  medleys/mixes only as a last resort (they are long compilations).
  """
  def rank(title) do
    title = title |> to_string() |> String.downcase()

    cond do
      title =~ ~r/\bofficial (music )?video\b/ -> 0
      title =~ ~r/\bofficial audio\b/ -> 1
      title =~ ~r/\blyrics?\b/ -> 1
      title =~ ~r/\b(medley|mashup|compilation|playlist)\b/ -> 3
      true -> 2
    end
  end

  @doc """
  Normalizes a title so `"Song - Artist (Official Video)"` and
  `"Artist – Song"` style duplicates compare equal enough to be recognized.
  """
  def normalize_title(title) do
    title
    |> clean_title()
    |> String.downcase()
    |> String.replace(~r/\b(feat\.?|ft\.?|featuring)\b.*$/, " ")
    |> String.replace(~r/[^a-z0-9]+/, " ")
    |> String.trim()
  end

  @doc """
  Removes YouTube noise like `(Official Video)` or `[HD]` from a title.
  """
  def clean_title(title) do
    query =
      title
      |> to_string()
      |> String.replace(~r/[\(\[][^\)\]]*[\)\]]/, " ")
      |> String.replace(
        ~r/\b(official|video|lyrics?|audio|hd|hq|mv|m\/v|live|remaster(ed)?|visuali[sz]er)\b/i,
        " "
      )
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

    if query == "", do: to_string(title), else: query
  end

  @doc """
  Infers an artist from a YouTube title like `"Artist - Song (Official Video)"`.
  """
  def artist_from_title(title) do
    title
    |> clean_title()
    |> String.split([" - ", " – ", " | ", " // "], parts: 2)
    |> case do
      [artist, _song] -> presence(artist)
      _ -> nil
    end
  end

  # Artists of the queue, most frequent first.
  defp taste_artists(songs) do
    channel_titles =
      songs
      |> Enum.map(& &1.youtube_id)
      |> YouTube.video_channel_titles()
      |> case do
        {:ok, titles} -> titles
        {:error, _reason} -> %{}
      end

    songs
    |> Enum.map(fn song ->
      artist_for(song, Map.get(channel_titles, song.youtube_id))
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {_artist, count} -> -count end)
    |> Enum.map(fn {artist, _count} -> artist end)
  end

  defp artist_for(song, channel_title) do
    clean_channel(channel_title) || artist_from_title(song.title)
  end

  defp fallback_query(songs) do
    case List.last(songs) do
      nil -> ""
      song -> clean_title(song.title)
    end
  end

  # "ArtistVEVO", "Artist - Topic" and "Artist Official" all mean "Artist".
  defp clean_channel(nil), do: nil

  defp clean_channel(channel) do
    channel
    |> String.replace(~r/\s*-\s*topic$/i, "")
    |> String.replace(~r/\s*vevo$/i, "")
    |> String.replace(~r/\s*(official|music|records|channel)$/i, "")
    |> presence()
  end

  defp quote_artist(artist) do
    ~s("#{artist |> String.replace("\"", "")}")
  end

  defp presence(nil), do: nil

  defp presence(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
