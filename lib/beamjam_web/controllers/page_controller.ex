defmodule BeamjamWeb.PageController do
  use BeamjamWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
