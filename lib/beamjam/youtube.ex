defmodule Beamjam.YouTube do
  @moduledoc """
  Minimal client for the YouTube Data API v3 search endpoint.
  """

  @search_url "https://www.googleapis.com/youtube/v3/search"

  @doc """
  Searches YouTube for videos matching `query`.

  Returns `{:ok, %{items: items, next_page_token: token, prev_page_token: token}}`
  or `{:error, reason}`. `page_token` is the token returned for a previous
  result page (YouTube paginates with tokens, not page numbers).
  """
  def search(query, page_token \\ nil, per_page \\ 10) do
    query = String.trim(query || "")

    cond do
      query == "" ->
        {:ok, %{items: [], next_page_token: nil, prev_page_token: nil}}

      api_key = api_key() ->
        do_search(query, page_token, per_page, api_key)

      true ->
        {:error, :missing_api_key}
    end
  end

  defp do_search(query, page_token, per_page, api_key) do
    params =
      [key: api_key, part: "snippet", q: query, type: "video", maxResults: per_page]
      |> maybe_put(:pageToken, page_token)

    case Req.get(@search_url, [params: params] ++ req_options()) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        {:ok,
         %{
           items:
             body |> Map.get("items", []) |> Enum.map(&parse_item/1) |> Enum.reject(&is_nil/1),
           next_page_token: body["nextPageToken"],
           prev_page_token: body["prevPageToken"]
         }}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp parse_item(%{"id" => %{"videoId" => video_id}, "snippet" => snippet}) do
    %{
      id: video_id,
      youtube_id: video_id,
      title: snippet["title"],
      thumbnail_url:
        get_in(snippet, ["thumbnails", "medium", "url"]) ||
          get_in(snippet, ["thumbnails", "default", "url"])
    }
  end

  defp parse_item(_item), do: nil

  defp maybe_put(options, _key, nil), do: options
  defp maybe_put(options, key, value), do: Keyword.put(options, key, value)

  defp api_key do
    case Application.get_env(:beamjam, :youtube_api_key) do
      key when is_binary(key) and key != "" -> key
      _ -> nil
    end
  end

  defp req_options do
    Application.get_env(:beamjam, :youtube_req_options, [])
  end
end
