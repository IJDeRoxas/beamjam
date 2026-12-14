defmodule BeamjamWeb.PageControllerTest do
  use BeamjamWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "The aux cord,"
    assert html =~ "Explore rooms"
    assert html =~ "Shared listening rooms"
  end
end
