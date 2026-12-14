defmodule Beamjam.Repo do
  use Ecto.Repo,
    otp_app: :beamjam,
    adapter: Ecto.Adapters.Postgres
end
