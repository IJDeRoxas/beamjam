defmodule Beamjam.MusicBrainz do
  @moduledoc """
  Best-effort genre lookup for an artist, using the MusicBrainz artist search.

  MusicBrainz is free and needs no API key, but it is an external service: any
  failure simply returns `nil` so discovery can fall back to artist-only
  queries.
  """

  @artist_url "https://musicbrainz.org/ws/2/artist"
  @user_agent "Beamjam/0.1 (https://beamjam.app)"

  @doc """
  Returns the most voted genre tag of the artist, or `nil`.
  """
  def genre_for(artist) when is_binary(artist) do
    artist = artist |> String.replace("\"", "") |> String.trim()

    if artist == "" do
      nil
    else
      artist
      |> search_artist()
      |> case do
        %{"tags" => tags} when is_list(tags) ->
          tags
          |> Enum.max_by(&Map.get(&1, "count", 0), fn -> nil end)
          |> case do
            %{"name" => name} when is_binary(name) -> name
            _ -> nil
          end

        _ ->
          nil
      end
    end
  end

  def genre_for(_artist), do: nil

  defp search_artist(artist) do
    params = [query: ~s(artist:"#{artist}"), fmt: "json", limit: 1]

    case Req.get(@artist_url, [params: params] ++ req_options()) do
      {:ok, %Req.Response{status: 200, body: %{"artists" => [found | _]}}} -> found
      _ -> nil
    end
  end

  defp req_options do
    [
      headers: [{"User-Agent", @user_agent}],
      receive_timeout: 3_000,
      retry: false
    ] ++ Application.get_env(:beamjam, :musicbrainz_req_options, [])
  end
end
