defmodule BeamjamWeb.RoomLive.Index do
  use BeamjamWeb, :live_view

  alias Beamjam.Rooms

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Rooms
        <:subtitle>Browse rooms or create your own.</:subtitle>
        <:actions>
          <.button
            :if={@current_scope && @current_scope.user}
            variant="primary"
            navigate={~p"/rooms/new"}
          >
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
          <div class="flex gap-4">
            <.link navigate={~p"/rooms/#{room.slug}"}>Open</.link>
            <.link
              :if={@current_scope && @current_scope.user && @current_scope.user.id == room.user_id}
              navigate={~p"/rooms/#{room.slug}/edit"}
            >
              Edit
            </.link>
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
    {:ok, assign(socket, :page_title, "Rooms")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {rooms, meta} = Rooms.list_rooms(params)
    {:noreply, assign(socket, rooms: rooms, meta: meta)}
  end

  @impl true
  def handle_event("update-filter", params, socket) do
    params = Map.delete(params, "_target")
    {:noreply, push_patch(socket, to: ~p"/rooms?#{params}")}
  end
end
