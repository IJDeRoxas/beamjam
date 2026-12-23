defmodule BeamjamWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use BeamjamWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="flex min-h-screen flex-col">
      <header class="sticky top-0 z-40 border-b border-base-300/60 bg-base-100/80 backdrop-blur-xl">
        <div class="mx-auto flex h-16 w-full max-w-6xl items-center gap-3 px-4 sm:px-6 lg:px-8">
          <.link navigate={~p"/"} class="group flex items-center gap-2.5">
            <.logo
              id="beamjam-logo-header"
              class="size-9 transition duration-300 group-hover:-rotate-6"
            />
            <span class="text-lg font-black tracking-tight">beamjam</span>
          </.link>

          <%= if @current_scope && @current_scope.user do %>
            <nav class="ml-4 hidden items-center gap-1 sm:flex">
              <.link
                navigate={~p"/rooms"}
                class="rounded-full px-3 py-1.5 text-sm font-medium text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
              >
                Rooms
              </.link>
            </nav>
          <% end %>

          <div class="ml-auto flex items-center gap-2">
            <.theme_toggle />

            <%= if @current_scope && @current_scope.user do %>
              <.link
                navigate={~p"/rooms/new"}
                class="hidden items-center gap-1.5 rounded-full bg-brand px-4 py-2 text-sm font-semibold text-white shadow-lg shadow-brand/25 transition duration-300 hover:-translate-y-0.5 hover:bg-brand/90 sm:inline-flex"
              >
                <.icon name="hero-plus" class="size-4" /> New room
              </.link>

              <details class="group relative">
                <summary class="flex cursor-pointer list-none items-center gap-2 rounded-full border border-base-300 bg-base-100 py-1 pl-1 pr-2.5 text-sm transition hover:border-base-content/30 [&::-webkit-details-marker]:hidden">
                  <span class="grid size-7 place-items-center rounded-full bg-gradient-to-br from-brand to-jam text-xs font-bold text-white">
                    {user_initial(@current_scope.user.email)}
                  </span>
                  <span class="hidden max-w-32 truncate text-base-content/70 md:inline">
                    {@current_scope.user.email}
                  </span>
                  <.icon
                    name="hero-chevron-down"
                    class="size-3.5 text-base-content/50 transition group-open:rotate-180"
                  />
                </summary>

                <div class="absolute right-0 top-full mt-2 w-60 overflow-hidden rounded-2xl border border-base-300 bg-base-100 p-1.5 shadow-2xl shadow-black/10">
                  <p class="truncate px-3 py-2 text-xs text-base-content/50">
                    Signed in as
                    <span class="font-semibold text-base-content/80">{@current_scope.user.email}</span>
                  </p>
                  <.link
                    navigate={~p"/users/settings"}
                    class="flex items-center gap-2 rounded-xl px-3 py-2 text-sm transition hover:bg-base-200"
                  >
                    <.icon name="hero-cog-6-tooth" class="size-4 text-base-content/50" /> Settings
                  </.link>
                  <.link
                    href={~p"/users/log-out"}
                    method="delete"
                    class="flex items-center gap-2 rounded-xl px-3 py-2 text-sm text-error transition hover:bg-error/10"
                  >
                    <.icon name="hero-arrow-right-on-rectangle" class="size-4" /> Log out
                  </.link>
                </div>
              </details>
            <% else %>
              <.link
                navigate={~p"/users/log-in"}
                class="rounded-full px-3 py-2 text-sm font-medium text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
              >
                Log in
              </.link>
              <.link
                navigate={~p"/users/register"}
                class="rounded-full bg-brand px-4 py-2 text-sm font-semibold text-white shadow-lg shadow-brand/25 transition duration-300 hover:-translate-y-0.5 hover:bg-brand/90"
              >
                Get started
              </.link>
            <% end %>
          </div>
        </div>
      </header>

      <main class="mx-auto w-full max-w-6xl flex-1 px-4 py-10 sm:px-6 lg:px-8">
        {render_slot(@inner_block)}
      </main>

      <footer class="border-t border-base-300/60">
        <div class="mx-auto flex w-full max-w-6xl flex-col gap-6 px-4 py-10 sm:px-6 lg:flex-row lg:items-center lg:justify-between lg:px-8">
          <div class="flex items-start gap-3">
            <.logo id="beamjam-logo-footer" class="size-8 shrink-0" />
            <div>
              <p class="text-sm font-black tracking-tight">beamjam</p>
              <p class="mt-1 max-w-xs text-sm text-base-content/60">
                Shared listening rooms for the people you press play with.
              </p>
            </div>
          </div>

          <nav class="flex flex-wrap items-center gap-x-5 gap-y-2 text-sm text-base-content/60">
            <.link navigate={~p"/"} class="transition hover:text-base-content">Home</.link>
            <%= if @current_scope && @current_scope.user do %>
              <.link navigate={~p"/rooms"} class="transition hover:text-base-content">Rooms</.link>
              <.link navigate={~p"/rooms/new"} class="transition hover:text-base-content">
                New room
              </.link>
              <.link navigate={~p"/users/settings"} class="transition hover:text-base-content">
                Settings
              </.link>
            <% else %>
              <.link navigate={~p"/users/log-in"} class="transition hover:text-base-content">
                Log in
              </.link>
              <.link navigate={~p"/users/register"} class="transition hover:text-base-content">
                Create account
              </.link>
            <% end %>
          </nav>

          <p class="text-xs text-base-content/40">
            © {DateTime.utc_now().year} Beamjam · Built with Phoenix &amp; LiveView
          </p>
        </div>
      </footer>

      <.flash_group flash={@flash} />
    </div>
    """
  end

  @doc """
  Renders the Beamjam logo mark.

  ## Examples

      <.logo class="size-9" />
      <.logo id="footer-logo" class="size-6" />
  """
  attr :id, :string, default: "beamjam-logo", doc: "unique id used for the gradient"
  attr :class, :any, default: "size-9"

  def logo(assigns) do
    ~H"""
    <svg viewBox="0 0 40 40" class={@class} role="img" aria-label="Beamjam">
      <defs>
        <linearGradient id={@id} x1="4" y1="36" x2="36" y2="4" gradientUnits="userSpaceOnUse">
          <stop stop-color="#4f46e5" />
          <stop offset="0.55" stop-color="#818cf8" />
          <stop offset="1" stop-color="#06b6d4" />
        </linearGradient>
      </defs>
      <rect width="40" height="40" rx="12" fill={"url(##{@id})"} />
      <g fill="#0b0e1a">
        <rect x="9.5" y="19" width="3.5" height="10" rx="1.75" />
        <rect x="15.5" y="13" width="3.5" height="16" rx="1.75" />
        <rect x="21.5" y="8" width="3.5" height="21" rx="1.75" />
        <rect x="27.5" y="16" width="3.5" height="13" rx="1.75" />
      </g>
    </svg>
    """
  end

  defp user_initial(email) do
    email
    |> to_string()
    |> String.first()
    |> Kernel.||("?")
    |> String.upcase()
  end

  # Social/link preview metadata (used by root.html.heex). Pages can override
  # any of these by assigning :og_title, :og_description, :og_url, :og_image
  # or :og_image_alt.
  @default_meta_description "Beamjam is a shared listening room: queue YouTube tracks together and keep everyone on the same beat."

  defp meta_title(assigns) do
    assigns[:og_title] || assigns[:page_title] || "Shared listening rooms · Beamjam"
  end

  defp meta_description(assigns) do
    assigns[:og_description] || @default_meta_description
  end

  defp meta_url(assigns) do
    assigns[:og_url] || assigns[:share_url] || BeamjamWeb.Endpoint.url() <> "/"
  end

  defp meta_image(assigns) do
    assigns[:og_image] || BeamjamWeb.Endpoint.url() <> "/images/og-image.png"
  end

  defp meta_image_alt(assigns) do
    assigns[:og_image_alt] || "Beamjam: shared listening rooms"
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        auto_hide={false}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        auto_hide={false}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="relative hidden items-center rounded-full border border-base-300 bg-base-200/60 p-1 sm:flex">
      <span
        class="absolute left-1 top-1 size-8 rounded-full bg-base-100 shadow-sm transition-all duration-300 [[data-theme=light]_&]:left-9 [[data-theme=dark]_&]:left-[4.25rem] [[data-theme-source=system]_&]:left-1!"
        aria-hidden="true"
      />

      <button
        class="relative z-10 grid size-8 cursor-pointer place-items-center rounded-full text-base-content/60 transition hover:text-base-content"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
        title="System theme"
        aria-label="Use the system theme"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4" />
      </button>

      <button
        class="relative z-10 grid size-8 cursor-pointer place-items-center rounded-full text-base-content/60 transition hover:text-base-content"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        title="Light theme"
        aria-label="Use the light theme"
      >
        <.icon name="hero-sun-micro" class="size-4" />
      </button>

      <button
        class="relative z-10 grid size-8 cursor-pointer place-items-center rounded-full text-base-content/60 transition hover:text-base-content"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        title="Dark theme"
        aria-label="Use the dark theme"
      >
        <.icon name="hero-moon-micro" class="size-4" />
      </button>
    </div>
    """
  end
end
