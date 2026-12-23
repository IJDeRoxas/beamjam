defmodule BeamjamWeb.PageController do
  use BeamjamWeb, :controller

  def home(conn, _params) do
    conn
    |> assign(:og_title, "Beamjam · shared listening rooms")
    |> assign(
      :og_description,
      "Turn YouTube into a room full of people: queue tracks, skip together, and keep everyone on the same beat in real time."
    )
    |> render(:home)
  end
end
