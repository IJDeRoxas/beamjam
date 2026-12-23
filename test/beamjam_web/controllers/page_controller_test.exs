defmodule BeamjamWeb.PageControllerTest do
  use BeamjamWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "The aux cord,"
    assert html =~ "Explore rooms"
    assert html =~ "Shared listening rooms"
  end

  test "GET / includes social preview metadata", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)
    base_url = BeamjamWeb.Endpoint.url()

    assert html =~ ~s(property="og:title" content="Beamjam · shared listening rooms")
    assert html =~ ~s(property="og:image" content="#{base_url}/images/og-image.png")
    assert html =~ ~s(property="og:url" content="#{base_url}/")
    assert html =~ ~s(name="twitter:card" content="summary_large_image")
    assert html =~ ~s(rel="canonical" href="#{base_url}/")
  end
end
