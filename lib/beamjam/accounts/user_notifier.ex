defmodule Beamjam.Accounts.UserNotifier do
  import Swoosh.Email

  alias Beamjam.Mailer
  alias Beamjam.Accounts.User

  # Delivers the email using the application mailer.
  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from({"Beamjam", "irishjohnderoxas@gmail.com"})
      |> subject(subject)
      |> text_body(body)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  # In local development the app is reachable both on localhost and on the
  # machine's LAN address, so emails list every URL the link can be opened
  # from (e.g. a phone on the same network).
  defp urls_for(url) do
    uri = URI.parse(url)
    base_urls = Application.get_env(:beamjam, :email_alternate_base_urls, [])

    alternates =
      Enum.map(base_urls, fn base ->
        base = URI.parse(base)
        URI.to_string(%{uri | scheme: base.scheme, host: base.host, port: base.port})
      end)

    [url | alternates]
  end

  defp url_list(url), do: url |> urls_for() |> Enum.join("\n")

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    deliver(user.email, "Update email instructions", """

    ==============================

    Hi #{user.email},

    You can change your email by visiting the URL below:

    #{url_list(url)}

    If you didn't request this change, please ignore this.

    ==============================
    """)
  end

  @doc """
  Deliver instructions to log in with a magic link.
  """
  def deliver_login_instructions(user, url) do
    case user do
      %User{confirmed_at: nil} -> deliver_confirmation_instructions(user, url)
      _ -> deliver_magic_link_instructions(user, url)
    end
  end

  defp deliver_magic_link_instructions(user, url) do
    deliver(user.email, "Log in instructions", """

    ==============================

    Hi #{user.email},

    You can log into your account by visiting one of the URLs below:

    #{url_list(url)}

    If you didn't request this email, please ignore this.

    ==============================
    """)
  end

  defp deliver_confirmation_instructions(user, url) do
    deliver(user.email, "Confirmation instructions", """

    ==============================

    Hi #{user.email},

    You can confirm your account by visiting one of the URLs below:

    #{url_list(url)}

    If you didn't create an account with us, please ignore this.

    ==============================
    """)
  end
end
