defmodule BeamjamWeb.RoomLive.Form do
  use BeamjamWeb, :live_view

  alias Beamjam.Rooms
  alias Beamjam.Rooms.Room

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {@page_title}
        <:subtitle>
          Rooms are public to watch. The room address is generated from its name.
        </:subtitle>
      </.header>

      <.form for={@form} id="room-form" phx-change="validate" phx-submit="save" class="mt-6">
        <.input field={@form[:name]} type="text" label="Name" placeholder="e.g. Lofi beats" />

        <p :if={@room.slug} class="mt-2 text-sm text-zinc-500">
          Room address: <span class="font-mono">/rooms/{@room.slug}</span>
        </p>

        <footer class="mt-6 flex gap-2">
          <.button phx-disable-with="Saving..." variant="primary">Save room</.button>
          <.button navigate={@return_path}>Cancel</.button>
        </footer>
      </.form>
    </Layouts.app>
    """
  end

  @impl true
  def mount(params, _session, socket) do
    {:ok, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, _params) do
    room = %Room{}

    socket
    |> assign(:page_title, "New room")
    |> assign(:return_path, ~p"/rooms")
    |> assign(:room, room)
    |> assign(:form, to_form(Rooms.change_room(room)))
  end

  defp apply_action(socket, :edit, %{"slug" => slug}) do
    case Rooms.get_room_by_slug(slug) do
      %Room{user_id: user_id} = room
      when user_id == socket.assigns.current_scope.user.id ->
        socket
        |> assign(:page_title, "Edit room")
        |> assign(:return_path, ~p"/rooms/#{room.slug}")
        |> assign(:room, room)
        |> assign(:form, to_form(Rooms.change_room(room)))

      _room ->
        socket
        |> put_flash(:error, "You can only edit rooms that you created.")
        |> push_navigate(to: ~p"/rooms")
    end
  end

  @impl true
  def handle_event("validate", %{"room" => room_params}, socket) do
    changeset = Rooms.change_room(socket.assigns.room, room_params)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("save", %{"room" => room_params}, socket) do
    save_room(socket, socket.assigns.live_action, room_params)
  end

  defp save_room(socket, :new, room_params) do
    case Rooms.create_room(socket.assigns.current_scope, room_params) do
      {:ok, room} ->
        {:noreply,
         socket
         |> put_flash(:info, "Room created successfully.")
         |> push_navigate(to: ~p"/rooms/#{room.slug}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  defp save_room(socket, :edit, room_params) do
    case Rooms.update_room(socket.assigns.current_scope, socket.assigns.room, room_params) do
      {:ok, room} ->
        {:noreply,
         socket
         |> put_flash(:info, "Room updated successfully.")
         |> push_navigate(to: ~p"/rooms/#{room.slug}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end
end
