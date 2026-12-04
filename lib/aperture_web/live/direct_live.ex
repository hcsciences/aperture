defmodule ApertureWeb.DirectLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Messaging}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Messages")
     |> assign(:convo, nil)
     |> assign(:new_query, "")
     |> assign(:new_results, [])
     |> assign(:new_selected, [])
     |> load_inbox()}
  end

  defp me(socket), do: socket.assigns.current_scope.user
  defp load_inbox(socket), do: assign(socket, :inbox, Messaging.list_conversations(me(socket)))

  @impl true
  def handle_params(params, _uri, socket) do
    if old = socket.assigns.convo,
      do: Phoenix.PubSub.unsubscribe(Aperture.PubSub, Messaging.conversation_topic(old.id))

    case socket.assigns.live_action do
      :thread ->
        case Messaging.get_conversation(me(socket), params["id"]) do
          {:ok, convo} ->
            if connected?(socket), do: Messaging.subscribe_conversation(convo.id)
            Messaging.mark_read(me(socket), convo)

            {:noreply,
             socket
             |> assign(:convo, convo)
             |> assign(:page_title, Messaging.display_title(convo, me(socket)))
             |> assign(:message_form, to_form(%{"body" => ""}, as: :message))
             |> stream(:messages, Messaging.list_messages(convo, limit: 100), reset: true)}

          _ ->
            {:noreply,
             socket
             |> put_flash(:error, "Conversation not found.")
             |> push_patch(to: ~p"/direct/inbox")}
        end

      _ ->
        {:noreply, assign(socket, convo: nil, page_title: "Messages")}
    end
  end

  @impl true
  def handle_event("send", %{"message" => %{"body" => body}}, socket) do
    case Messaging.send_message(me(socket), socket.assigns.convo, %{"body" => body}) do
      {:ok, _} ->
        {:noreply, assign(socket, :message_form, to_form(%{"body" => ""}, as: :message))}

      {:error, :blocked} ->
        {:noreply, put_flash(socket, :error, "You can't message this account.")}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("react", %{"id" => id}, socket) do
    with %{} = m <- Messaging.get_message(id), do: Messaging.toggle_reaction(me(socket), m)
    {:noreply, socket}
  end

  def handle_event("unsend", %{"id" => id}, socket) do
    with %{} = m <- Messaging.get_message(id), do: Messaging.unsend_message(me(socket), m)
    {:noreply, socket}
  end

  def handle_event("new_search", %{"q" => q}, socket) do
    results =
      if String.trim(q) == "",
        do: [],
        else: q |> Accounts.search_users(15) |> Enum.reject(&(&1.id == me(socket).id))

    {:noreply, assign(socket, new_query: q, new_results: results)}
  end

  def handle_event("new_toggle", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)
    sel = socket.assigns.new_selected

    sel =
      if Enum.any?(sel, &(&1.id == user.id)),
        do: Enum.reject(sel, &(&1.id == user.id)),
        else: sel ++ [user]

    {:noreply, assign(socket, :new_selected, sel)}
  end

  def handle_event("new_start", params, socket) do
    result =
      case socket.assigns.new_selected do
        [] -> {:error, "Choose at least one person."}
        [one] -> Messaging.get_or_create_direct(me(socket), one)
        many -> Messaging.create_group(me(socket), many, blank(params["title"]))
      end

    case result do
      {:ok, convo} ->
        {:noreply,
         socket
         |> assign(new_selected: [], new_results: [], new_query: "")
         |> load_inbox()
         |> push_patch(to: ~p"/direct/t/#{convo.id}")}

      {:error, msg} when is_binary(msg) ->
        {:noreply, put_flash(socket, :error, msg)}

      _ ->
        {:noreply, put_flash(socket, :error, "You can't message this account.")}
    end
  end

  defp blank(nil), do: nil
  defp blank(s), do: if(String.trim(s) == "", do: nil, else: s)

  @impl true
  def handle_info({:new_message, msg}, socket) do
    if socket.assigns.convo && msg.conversation_id == socket.assigns.convo.id do
      Messaging.mark_read(me(socket), socket.assigns.convo)
      {:noreply, stream_insert(socket, :messages, msg)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:message_updated, msg}, socket),
    do: {:noreply, stream_insert(socket, :messages, msg)}

  def handle_info({:message_deleted, id}, socket),
    do: {:noreply, stream_delete_by_dom_id(socket, :messages, "messages-#{id}")}

  def handle_info({:inbox_updated, _}, socket), do: {:noreply, load_inbox(socket)}
  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={:direct}
      mode={:full}
    >
      <div class="grid h-[calc(100dvh-7rem)] md:h-dvh md:grid-cols-[360px_1fr]">
        <aside
          class={[
            "flex min-h-0 flex-col border-r border-line",
            @live_action == :thread && "hidden md:flex"
          ]}
          aria-label="Conversations"
        >
          <div class="flex items-center justify-between px-5 pt-6 pb-4">
            <h1 class="text-xl font-bold">{@current_scope.user.username}</h1>
            <.link
              patch={~p"/direct/new"}
              class="rounded-full p-1.5 hover:bg-sunken"
              aria-label="New message"
            ><.icon name="hero-pencil-square" class="size-6" /></.link>
          </div>
          <h2 class="px-5 pb-2 text-sm font-bold">Messages</h2>
          <ul class="min-h-0 flex-1 overflow-y-auto" id="inbox">
            <li :for={%{conversation: c, last_message: last} <- @inbox}>
              <.link
                patch={~p"/direct/t/#{c.id}"}
                class={[
                  "flex items-center gap-3 px-5 py-2.5 hover:bg-sunken",
                  @convo && @convo.id == c.id && "bg-sunken"
                ]}
              >
                <.convo_avatar convo={c} me={@current_scope.user} />
                <div class="min-w-0 flex-1 text-sm">
                  <p class={["truncate", c.unread && "font-bold"]}>
                    {Messaging.display_title(c, @current_scope.user)}
                  </p>
                  <p class={[
                    "truncate",
                    c.unread && "font-semibold text-ink",
                    !c.unread && "text-muted"
                  ]}>
                    {preview(last, @current_scope.user)}<span :if={last}> · {ago(last.inserted_at)}</span>
                  </p>
                </div>
                <span :if={c.unread} class="size-2 rounded-full bg-action" aria-label="Unread" />
              </.link>
            </li>
            <li :if={@inbox == []} class="px-5 py-10 text-center text-sm text-muted">
              No messages yet.
            </li>
          </ul>
        </aside>

        <section
          class={["flex min-h-0 flex-col", @live_action != :thread && "hidden md:flex"]}
          aria-label="Conversation"
        >
          <%= if @convo do %>
            <header class="flex items-center gap-3 border-b border-line px-4 py-3">
              <.link patch={~p"/direct/inbox"} class="md:hidden" aria-label="Back"><.icon
                name="hero-chevron-left"
                class="size-6"
              /></.link>
              <.convo_avatar convo={@convo} me={@current_scope.user} size="sm" />
              <div class="min-w-0 flex-1 text-sm">
                <p class="truncate font-semibold">
                  {Messaging.display_title(@convo, @current_scope.user)}
                </p>
                <p :if={@convo.is_group} class="truncate text-xs text-muted">
                  {length(@convo.users)} members
                </p>
              </div>
              <.link
                :if={!@convo.is_group}
                navigate={
                  ~p"/#{hd(Messaging.other_users(@convo, @current_scope.user) ++ [@current_scope.user]).username}"
                }
                class="rounded-full p-1.5 hover:bg-sunken"
                aria-label="View profile"
              >
                <.icon name="hero-information-circle" class="size-6" />
              </.link>
            </header>
            <div
              id="messages"
              phx-update="stream"
              phx-hook="ScrollBottom"
              class="min-h-0 flex-1 space-y-1 overflow-y-auto px-4 py-4"
            >
              <.message
                :for={{id, m} <- @streams.messages}
                id={id}
                message={m}
                me={@current_scope.user}
                group={@convo.is_group}
              />
            </div>
            <.form for={@message_form} id="message-form" phx-submit="send" class="p-4">
              <div class="flex items-end gap-2 rounded-3xl px-4 py-2 ring-1 ring-line focus-within:ring-2 focus-within:ring-action">
                <textarea
                  name={@message_form[:body].name}
                  id="message-body"
                  rows="1"
                  placeholder="Message…"
                  phx-hook="SubmitOnEnter"
                  maxlength="4000"
                  class="max-h-32 min-w-0 flex-1 resize-none border-0 bg-transparent p-1 text-sm focus:ring-0 focus:outline-none"
                  aria-label="Message"
                >{@message_form[:body].value}</textarea>
                <button class="cursor-pointer p-1 text-sm font-semibold text-action">Send</button>
              </div>
            </.form>
          <% else %>
            <div class="flex flex-1 items-center justify-center">
              <.empty_state icon="hero-paper-airplane" title="Your messages">
                Send private messages, photos and posts to a friend or group.
                <div class="mt-4">
                  <.button variant="primary" patch={~p"/direct/new"}>Send message</.button>
                </div>
              </.empty_state>
            </div>
          <% end %>
        </section>
      </div>

      <.modal
        :if={@live_action == :new}
        id="new-message"
        show
        title="New message"
        on_cancel={JS.patch(~p"/direct/inbox")}
      >
        <form
          id="new-message-search"
          phx-change="new_search"
          phx-submit="new_search"
          class="border-b border-line px-4 py-2"
        >
          <div class="flex flex-wrap items-center gap-2">
            <span class="text-sm font-semibold">To:</span>
            <span
              :for={u <- @new_selected}
              class="flex items-center gap-1 rounded-full bg-action/10 px-2 py-0.5 text-sm font-semibold text-action"
            >
              {u.username}<button
                type="button"
                phx-click="new_toggle"
                phx-value-id={u.id}
                class="cursor-pointer"
                aria-label={"Remove #{u.username}"}
              ><.icon name="hero-x-mark-mini" class="size-4" /></button>
            </span>
            <input
              name="q"
              value={@new_query}
              placeholder="Search…"
              autocomplete="off"
              phx-debounce="200"
              phx-mounted={JS.focus()}
              class="min-w-24 flex-1 border-0 bg-transparent p-1 text-sm focus:ring-0 focus:outline-none"
              aria-label="Search people"
            />
          </div>
        </form>
        <ul class="max-h-72 overflow-y-auto py-1">
          <li :for={u <- @new_results}>
            <button
              type="button"
              phx-click="new_toggle"
              phx-value-id={u.id}
              class="flex w-full cursor-pointer items-center gap-3 px-4 py-2 text-left hover:bg-sunken"
            >
              <.avatar user={u} size="md" />
              <span class="min-w-0 flex-1 text-sm"><.username user={u} /><span class="block truncate text-muted">{u.name}</span></span>
              <.icon
                :if={Enum.any?(@new_selected, &(&1.id == u.id))}
                name="hero-check-circle-solid"
                class="size-6 text-action"
              />
            </button>
          </li>
          <li
            :if={@new_results == [] && @new_query != ""}
            class="px-4 py-6 text-center text-sm text-muted"
          >
            No account found.
          </li>
        </ul>
        <form id="new-start" phx-submit="new_start" class="space-y-2 border-t border-line p-4">
          <input
            :if={length(@new_selected) > 1}
            name="title"
            placeholder="Group name (optional)"
            maxlength="80"
            class="block w-full rounded-lg border-0 bg-sunken px-3 py-2 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
          />
          <.button variant="primary" class="w-full" disabled={@new_selected == []}>Chat</.button>
        </form>
      </.modal>
    </Layouts.app>
    """
  end

  attr :convo, :map, required: true
  attr :me, :map, required: true
  attr :size, :string, default: "lg"

  defp convo_avatar(assigns) do
    assigns = assign(assigns, :others, Messaging.other_users(assigns.convo, assigns.me))

    ~H"""
    <%= case @others do %>
      <% [one] -> %>
        <.avatar user={one} size={@size} />
      <% [a, b | _] -> %>
        <span class={["relative shrink-0", @size == "lg" && "size-14", @size == "sm" && "size-8"]}>
          <.avatar
            user={a}
            size={if(@size == "lg", do: "md", else: "xs")}
            class="absolute top-0 left-0"
          />
          <.avatar
            user={b}
            size={if(@size == "lg", do: "md", else: "xs")}
            class="absolute right-0 bottom-0 rounded-full ring-2 ring-paper"
          />
        </span>
      <% [] -> %>
        <.avatar user={@me} size={@size} />
    <% end %>
    """
  end

  attr :id, :string, required: true
  attr :message, :map, required: true
  attr :me, :map, required: true
  attr :group, :boolean, default: false

  defp message(assigns) do
    assigns = assign(assigns, :mine, assigns.message.sender_id == assigns.me.id)

    ~H"""
    <div id={@id} class={["group flex items-end gap-2", @mine && "flex-row-reverse"]}>
      <.avatar :if={!@mine} user={@message.sender} size="xs" class="mb-1" />
      <div class={["flex max-w-[70%] flex-col gap-1", @mine && "items-end"]}>
        <span :if={@group && !@mine} class="px-3 text-xs text-muted">{@message.sender.username}</span>

        <.link
          :if={@message.story}
          navigate={~p"/stories/#{@message.story.user.username}"}
          class="text-xs text-muted"
        >
          {if @mine, do: "You replied to their story", else: "Replied to your story"}
          <img
            :if={@message.story.media}
            src={Aperture.Media.thumb_url(@message.story.media)}
            alt=""
            class={["mt-1 h-28 w-20 rounded-lg object-cover", @mine && "ml-auto"]}
          />
        </.link>

        <.link
          :if={@message.shared_post}
          navigate={post_path(@message.shared_post)}
          class="block w-56 overflow-hidden rounded-2xl bg-sunken"
        >
          <div class="flex items-center gap-2 px-3 py-2 text-xs font-semibold">
            <.avatar user={@message.shared_post.user} size="xs" />{@message.shared_post.user.username}
          </div>
          <img
            :if={@message.shared_post.media != []}
            src={Aperture.Media.thumb_url(hd(@message.shared_post.media))}
            alt=""
            class="aspect-[3/4] w-full object-cover"
          />
          <p :if={@message.shared_post.caption} class="line-clamp-2 px-3 py-2 text-xs">
            {@message.shared_post.caption}
          </p>
        </.link>

        <p
          :if={@message.body}
          class={[
            "rounded-3xl px-4 py-2 text-sm break-words whitespace-pre-line",
            @mine && "bg-action text-action-ink",
            !@mine && "bg-sunken"
          ]}
        >
          {@message.body}
        </p>

        <span
          :if={@message.reactions != []}
          class="-mt-2 rounded-full bg-surface px-1.5 text-sm shadow ring-1 ring-line"
        >
          {@message.reactions |> Enum.map(& &1.emoji) |> Enum.uniq() |> Enum.join()}<span
            :if={length(@message.reactions) > 1}
            class="ml-0.5 text-xs text-muted"
          >{length(@message.reactions)}</span>
        </span>
      </div>
      <div class="mb-1 hidden items-center gap-1 text-muted group-hover:flex">
        <button
          type="button"
          phx-click="react"
          phx-value-id={@message.id}
          class="cursor-pointer rounded-full p-1 hover:bg-sunken"
          aria-label="React with heart"
        ><.icon name="hero-heart" class="size-4" /></button>
        <button
          :if={@mine}
          type="button"
          phx-click="unsend"
          phx-value-id={@message.id}
          data-confirm="Unsend this message?"
          class="cursor-pointer rounded-full p-1 hover:bg-sunken"
          aria-label="Unsend"
        ><.icon name="hero-arrow-uturn-left" class="size-4" /></button>
      </div>
    </div>
    """
  end

  defp preview(nil, _), do: "Say hi"

  defp preview(%{body: b, sender_id: sid}, me) when is_binary(b) and b != "",
    do: if(sid == me.id, do: "You: #{b}", else: b)

  defp preview(%{shared_post_id: id}, _) when not is_nil(id), do: "Shared a post"
  defp preview(%{story_id: id}, _) when not is_nil(id), do: "Replied to a story"
  defp preview(_, _), do: "Sent an attachment"
end
