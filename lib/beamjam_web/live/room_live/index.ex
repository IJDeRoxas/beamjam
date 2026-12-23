defmodule BeamjamWeb.RoomLive.Index do
  use BeamjamWeb, :live_view

  alias Beamjam.Rooms

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Rooms
        <:subtitle>Your rooms. Create one and share its link to listen together.</:subtitle>
        <:actions>
          <.button variant="primary" navigate={~p"/rooms/new"}>
            <.icon name="hero-plus" /> New room
          </.button>
        </:actions>
      </.header>

      <.filter_form meta={@meta} id="room-filter-form" fields={[:name, :slug]} />

      <Flop.Phoenix.table
        id="rooms-table"
        items={@rooms}
        meta={@meta}
        path={~p"/rooms"}
        opts={[
          container: true,
          container_attrs: [
            class: "mt-6 overflow-x-auto rounded-md bg-slate-100 dark:bg-slate-800 "
          ],
          table_attrs: [class: "w-full text-sm"],
          thead_tr_attrs: [
            class: "text-left text-xs font-medium uppercase tracking-wider text-base-content/50"
          ],
          thead_th_attrs: [class: "px-3 py-2 font-medium"],
          tbody_tr_attrs: fn _room ->
            [class: "transition-colors even:bg-base-content/[0.03] hover:bg-base-content/[0.06]"]
          end,
          tbody_td_attrs: [class: "px-3 py-3 align-middle"],
          no_results_content: "No rooms match your filters."
        ]}
      >
        <:col :let={room} label="Name" field={:name}>
          <.link navigate={~p"/rooms/#{room.slug}"} class="font-semibold hover:underline">
            {room.name}
          </.link>
        </:col>
        <:col :let={room} label="Slug" field={:slug}>{room.slug}</:col>
        <:col :let={room} label="Created" field={:inserted_at}>
          {Calendar.strftime(room.inserted_at, "%b %d, %Y")}
        </:col>
        <:action :let={room}>
          <div class="flex items-center gap-4">
            <.link navigate={~p"/rooms/#{room.slug}"}>Open</.link>
            <.link navigate={~p"/rooms/#{room.slug}/edit"}>Edit</.link>
            <button
              type="button"
              id={"delete-room-#{room.id}"}
              phx-click="delete_room"
              phx-value-slug={room.slug}
              data-confirm="Delete this room and its queue?"
              class="text-error transition hover:underline"
            >
              Delete
            </button>
          </div>
        </:action>
      </Flop.Phoenix.table>

      <Flop.Phoenix.pagination meta={@meta} path={~p"/rooms"} class="mt-6" />
    </Layouts.app>
    """
  end

  attr :meta, Flop.Meta, required: true
  attr :id, :string, default: nil
  attr :fields, :list, required: true

  defp filter_form(assigns) do
    assigns = assign(assigns, :form, to_form(assigns.meta))

    ~H"""
    <.form
      for={@form}
      id={@id}
      phx-change="update-filter"
      phx-submit="update-filter"
      phx-no-unused-field
      class="flex flex-wrap items-end gap-4"
    >
      <Flop.Phoenix.filter_fields :let={i} form={@form} fields={@fields}>
        <.input
          field={i.field}
          label={i.label}
          type={i.type}
          phx-debounce="300"
          {i.rest}
        />
      </Flop.Phoenix.filter_fields>
    </.form>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Rooms",
       og_description: "Browse your shared listening rooms on Beamjam."
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {rooms, meta} = Rooms.list_rooms(socket.assigns.current_scope, params)
    {:noreply, assign(socket, rooms: rooms, meta: meta, flop_params: params)}
  end

  @impl true
  def handle_event("update-filter", params, socket) do
    params = Map.delete(params, "_target")
    {:noreply, push_patch(socket, to: ~p"/rooms?#{params}")}
  end

  def handle_event("delete_room", %{"slug" => slug}, socket) do
    scope = socket.assigns.current_scope
    room = Rooms.get_room_by_slug(slug)

    socket =
      case room do
        %Rooms.Room{user_id: user_id} when user_id == scope.user.id ->
          case Rooms.delete_room(scope, room) do
            {:ok, _room} -> put_flash(socket, :info, "Room deleted.")
            {:error, _changeset} -> put_flash(socket, :error, "Could not delete the room.")
          end

        _room ->
          put_flash(socket, :error, "You can only delete rooms that you created.")
      end

    {rooms, meta} = Rooms.list_rooms(scope, socket.assigns.flop_params)
    {:noreply, assign(socket, rooms: rooms, meta: meta)}
  end
end
