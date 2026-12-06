defmodule ApertureWeb.PostLive do
  use ApertureWeb, :live_view

  alias Aperture.Posts
  alias Aperture.Posts.Post
  alias ApertureWeb.Live.PostActions

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    viewer = viewer(socket)

    case Posts.get_visible_post(viewer, id) do
      {:ok, post} ->
        if connected?(socket), do: Posts.subscribe(post.id)

        {:ok,
         socket
         |> assign(:post, post)
         |> assign(:page_title, page_title(post))
         |> assign(:reply_to, nil)
         |> assign(:show_likers, false)
         |> assign(:owner_menu, false)
         |> assign(:more, more_from(viewer, post))
         |> assign(:comment_form, to_form(%{"body" => ""}, as: :comment))
         |> load_comments()}

      _ ->
        {:ok, assign(socket, post: nil, page_title: "Post not found")}
    end
  end

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user

  defp page_title(post) do
    caption = if post.caption, do: ": \"#{String.slice(post.caption, 0, 60)}\"", else: ""
    "#{post.user.username} on Tinroll#{caption}"
  end

  defp more_from(viewer, post) do
    viewer
    |> Posts.list_profile_posts(post.user, :posts, limit: 7)
    |> Enum.reject(&(&1.id == post.id))
    |> Enum.take(6)
  end

  defp load_comments(socket) do
    assign(
      socket,
      :comments,
      Posts.list_comments(socket.assigns.post, viewer(socket), limit: 200)
    )
  end

  defp reload_post(socket) do
    case Posts.get_visible_post(viewer(socket), socket.assigns.post.id) do
      {:ok, post} -> assign(socket, :post, post)
      _ -> socket
    end
  end

  ## Events

  @impl true
  def handle_event("post:" <> _ = event, params, socket),
    do: PostActions.handle(event, params, socket)

  def handle_event("comment", %{"comment" => %{"body" => body}}, socket) do
    with %{} = user <- viewer(socket) do
      attrs = %{
        "body" => body,
        "parent_id" => socket.assigns.reply_to && socket.assigns.reply_to.id
      }

      case Posts.add_comment(user, socket.assigns.post, attrs) do
        {:ok, _} ->
          {:noreply,
           socket
           |> assign(:reply_to, nil)
           |> assign(:comment_form, to_form(%{"body" => ""}, as: :comment))
           |> load_comments()
           |> reload_post()}

        {:error, msg} when is_binary(msg) ->
          {:noreply, put_flash(socket, :error, msg)}

        {:error, _} ->
          {:noreply, socket}
      end
    else
      _ -> {:noreply, push_navigate(socket, to: ~p"/accounts/login")}
    end
  end

  def handle_event("reply", %{"id" => id}, socket) do
    comment = Enum.find(all_comments(socket), &(to_string(&1.id) == id))
    body = if comment, do: "@#{comment.user.username} ", else: ""

    {:noreply,
     socket
     |> assign(:reply_to, comment)
     |> assign(:comment_form, to_form(%{"body" => body}, as: :comment))}
  end

  def handle_event("cancel_reply", _, socket) do
    {:noreply,
     socket
     |> assign(:reply_to, nil)
     |> assign(:comment_form, to_form(%{"body" => ""}, as: :comment))}
  end

  def handle_event(event, %{"id" => id}, socket)
      when event in ~w(like_comment unlike_comment delete_comment pin_comment) do
    with %{} = user <- viewer(socket),
         %{} = c <- Posts.get_comment(id),
         true <- c.post_id == socket.assigns.post.id do
      case event do
        "like_comment" -> Posts.like_comment(user, c)
        "unlike_comment" -> Posts.unlike_comment(user, c)
        "delete_comment" -> Posts.delete_comment(user, c)
        "pin_comment" -> Posts.toggle_pin_comment(user, c)
      end

      {:noreply, socket |> load_comments() |> reload_post()}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("show_likers", _, socket) do
    post = socket.assigns.post
    owner? = viewer(socket) && viewer(socket).id == post.user_id

    if post.hide_like_count and not owner?,
      do: {:noreply, socket},
      else: {:noreply, assign(socket, show_likers: true, likers: Posts.list_likers(post))}
  end

  def handle_event("hide_likers", _, socket), do: {:noreply, assign(socket, :show_likers, false)}

  def handle_event("toggle_owner_menu", _, socket),
    do: {:noreply, assign(socket, :owner_menu, !socket.assigns.owner_menu)}

  def handle_event("owner", %{"action" => action}, socket) do
    user = viewer(socket)
    post = socket.assigns.post

    result =
      case action do
        "pin" ->
          Posts.pin_post(user, post)

        "unpin" ->
          Posts.unpin_post(user, post)

        "archive" ->
          Posts.archive_post(user, post)

        "unarchive" ->
          Posts.unarchive_post(user, post)

        "toggle_comments" ->
          Posts.update_post(user, post, %{"comments_disabled" => !post.comments_disabled})

        "toggle_likes" ->
          Posts.update_post(user, post, %{"hide_like_count" => !post.hide_like_count})

        "delete" ->
          Posts.delete_post(user, post)
      end

    case {action, result} do
      {"delete", {:ok, _}} ->
        {:noreply,
         socket |> put_flash(:info, "Post deleted.") |> push_navigate(to: ~p"/#{user.username}")}

      {_, {:ok, _}} ->
        {:noreply, socket |> assign(:owner_menu, false) |> reload_post()}

      {_, {:error, msg}} when is_binary(msg) ->
        {:noreply, put_flash(socket, :error, msg)}

      _ ->
        {:noreply, put_flash(socket, :error, "That didn't work.")}
    end
  end

  defp all_comments(socket), do: Enum.flat_map(socket.assigns.comments, &[&1 | &1.replies])

  ## PubSub

  @impl true
  def handle_info({:post_counts, _id, counts}, socket),
    do: {:noreply, update(socket, :post, &Map.merge(&1, counts))}

  def handle_info({event, _}, socket) when event in [:comment_added, :comment_deleted],
    do: {:noreply, load_comments(socket)}

  def handle_info({:post_updated, _}, socket), do: {:noreply, reload_post(socket)}

  def handle_info({:post_deleted, _}, socket) do
    {:noreply, socket |> put_flash(:info, "This post was deleted.") |> push_navigate(to: ~p"/")}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  ## Render

  @impl true
  def render(%{post: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav}>
      <.empty_state icon="hero-photo" title="This post isn't available">
        It may have been deleted, its account may be private, or it's scheduled for later.
        <.link navigate={~p"/"} class="font-semibold text-action">Go home</.link>
      </.empty_state>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns =
      assign(
        assigns,
        :owner?,
        assigns.current_scope && assigns.current_scope.user.id == assigns.post.user_id
      )

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} share_post={@share_post}>
      <div
        :if={@owner? && (Post.scheduled?(@post) || @post.status != "published")}
        class="mx-4 mb-4 flex items-center gap-3 rounded-xl border border-stamp/40 px-4 py-3 text-sm sm:mx-0"
      >
        <.icon
          name={if(@post.status == "published", do: "hero-clock", else: "hero-eye-slash")}
          class="size-5 text-stamp"
        />
        <p class="flex-1">
          <%= cond do %>
            <% @post.status == "draft" -> %>
              This is a draft. Only you can see it.
            <% @post.status == "archived" -> %>
              This post is archived. Only you can see it.
            <% true -> %>
              Scheduled for <strong>{long_datetime(@post.display_at)}</strong>. Only you can see it until then.
          <% end %>
        </p>
        <.link navigate={~p"/p/#{@post.id}/edit"} class="font-semibold text-action">Edit</.link>
      </div>

      <article
        id={"post-#{@post.id}"}
        class="grid overflow-hidden border-line md:grid-cols-[minmax(0,1fr)_400px] md:rounded-md md:border md:bg-surface"
        aria-label={"Post by #{@post.user.username}"}
      >
        <div class="bg-black md:flex md:items-center">
          <div class="w-full">
            <.post_media post={@post} id="post-media" fit="contain" autoplay={@post.kind == "reel"} />
          </div>
        </div>

        <div class="flex min-h-0 flex-col md:max-h-[min(88vh,820px)]">
          <div class="relative border-b border-line">
            <%!-- Others get the report flag in the header; the owner has the menu below. --%>
            <.post_header
              post={@post}
              current_user={if(!@owner? && @current_scope, do: @current_scope.user)}
              class="px-4 py-3"
            />
            <button
              :if={@owner?}
              type="button"
              phx-click="toggle_owner_menu"
              class="absolute top-3 right-3 cursor-pointer rounded-full p-1.5 hover:bg-sunken"
              aria-label="Post options"
            >
              <.icon name="hero-ellipsis-horizontal" class="size-5" />
            </button>
            <div
              :if={@owner_menu}
              phx-click-away="toggle_owner_menu"
              role="menu"
              class="absolute top-12 right-3 z-20 w-60 overflow-hidden rounded-xl bg-surface py-1 text-sm shadow-xl ring-1 ring-line"
            >
              <.link
                navigate={~p"/p/#{@post.id}/edit"}
                class="block px-4 py-2.5 hover:bg-sunken"
                role="menuitem"
              >Edit post and date</.link>
              <.owner_item
                action={if(@post.pinned_at, do: "unpin", else: "pin")}
                label={if(@post.pinned_at, do: "Unpin from profile", else: "Pin to profile")}
              />
              <.owner_item
                action={if(@post.status == "archived", do: "unarchive", else: "archive")}
                label={if(@post.status == "archived", do: "Show on profile", else: "Archive")}
              />
              <.owner_item
                action="toggle_likes"
                label={if(@post.hide_like_count, do: "Show like count", else: "Hide like count")}
              />
              <.owner_item
                action="toggle_comments"
                label={
                  if(@post.comments_disabled, do: "Turn on commenting", else: "Turn off commenting")
                }
              />
              <button
                type="button"
                role="menuitem"
                phx-click="owner"
                phx-value-action="delete"
                data-confirm="Delete this post? This can't be undone."
                class="block w-full cursor-pointer px-4 py-2.5 text-left font-semibold text-heart hover:bg-sunken"
              >Delete</button>
            </div>
          </div>

          <div id="comments" class="min-h-0 flex-1 space-y-4 overflow-y-auto px-4 py-4 text-sm">
            <div :if={@post.caption && @post.caption != ""} class="flex gap-3">
              <.link navigate={~p"/#{@post.user.username}"} class="shrink-0"><.avatar
                user={@post.user}
                size="sm"
              /></.link>
              <div class="min-w-0">
                <p class="rich break-words whitespace-pre-line">
                  <.link navigate={~p"/#{@post.user.username}"} class="mr-1 font-semibold">{@post.user.username}</.link>{rich(
                    @post.caption
                  )}
                </p>
                <p class="mt-1 text-xs text-muted">
                  <time
                    datetime={DateTime.to_iso8601(@post.display_at)}
                    title={long_datetime(@post.display_at)}
                  >{ago(@post.display_at)}</time>
                  <span :if={@post.edited_at}> · Edited</span>
                  <span
                    :if={Post.backdated?(@post)}
                    title={"Posted #{long_datetime(@post.inserted_at)}"}
                  > · Backdated</span>
                </p>
              </div>
            </div>

            <p :if={@post.comments_disabled} class="py-6 text-center text-muted">
              Commenting is turned off.
            </p>
            <p :if={@comments == [] and !@post.comments_disabled} class="py-6 text-center text-muted">
              No comments yet. Start the conversation.
            </p>

            <div :for={c <- @comments} id={"comment-#{c.id}"} class="space-y-3">
              <.comment
                comment={c}
                current_user={@current_scope && @current_scope.user}
                owner?={@owner?}
              />
              <div :if={c.replies != []} class="ml-11 space-y-3">
                <.comment
                  :for={r <- c.replies}
                  comment={r}
                  current_user={@current_scope && @current_scope.user}
                  owner?={@owner?}
                />
              </div>
            </div>
          </div>

          <div class="border-t border-line px-3">
            <.post_actions post={@post} current_user={@current_scope && @current_scope.user} />
            <div class="px-1 pb-3 text-sm">
              <button type="button" phx-click="show_likers" class="cursor-pointer text-left"><.likes_line
                post={@post}
                current_user={@current_scope && @current_scope.user}
              /></button>
              <.date_stamp
                at={@post.display_at}
                scheduled={Post.scheduled?(@post)}
                inline
                class="mt-1 block"
              />
            </div>
          </div>

          <div :if={@current_scope && !@post.comments_disabled} class="border-t border-line px-4 py-3">
            <p :if={@reply_to} class="mb-2 flex items-center justify-between text-xs text-muted">
              Replying to {@reply_to.user.username}
              <button type="button" phx-click="cancel_reply" class="cursor-pointer font-semibold">Cancel</button>
            </p>
            <.form
              for={@comment_form}
              id="comment-form"
              phx-submit="comment"
              class="flex items-center gap-3"
            >
              <textarea
                name={@comment_form[:body].name}
                id="comment-body"
                rows="1"
                placeholder="Add a comment…"
                maxlength="2200"
                phx-hook="SubmitOnEnter"
                class="min-w-0 flex-1 resize-none border-0 bg-transparent p-0 text-sm placeholder:text-muted focus:ring-0 focus:outline-none"
                aria-label="Add a comment"
              >{@comment_form[:body].value}</textarea>
              <button class="cursor-pointer text-sm font-semibold text-action">Post</button>
            </.form>
          </div>
        </div>
      </article>

      <section :if={@more != []} class="mt-12 border-t border-line px-4 pt-8 sm:px-0">
        <h2 class="mb-4 text-sm font-semibold text-muted">
          More posts from
          <.link navigate={~p"/#{@post.user.username}"} class="text-ink">{@post.user.username}</.link>
        </h2>
        <div class="grid grid-cols-3 gap-0.5 sm:gap-1">
          <.grid_tile :for={p <- @more} id={"more-#{p.id}"} post={p} />
        </div>
      </section>

      <.modal :if={@show_likers} id="likers" show title="Likes" on_cancel={JS.push("hide_likers")}>
        <ul class="max-h-[60vh] overflow-y-auto py-2">
          <li :for={u <- @likers} class="flex items-center gap-3 px-4 py-2">
            <.link navigate={~p"/#{u.username}"}><.avatar user={u} size="md" /></.link>
            <div class="min-w-0 flex-1 text-sm leading-tight">
              <.link navigate={~p"/#{u.username}"}><.username user={u} /></.link>
              <p class="truncate text-muted">{u.name}</p>
            </div>
          </li>
          <li :if={@likers == []} class="px-4 py-8 text-center text-sm text-muted">No likes yet.</li>
        </ul>
      </.modal>
    </Layouts.app>
    """
  end

  attr :action, :string, required: true
  attr :label, :string, required: true

  defp owner_item(assigns) do
    ~H"""
    <button
      type="button"
      role="menuitem"
      phx-click="owner"
      phx-value-action={@action}
      class="block w-full cursor-pointer px-4 py-2.5 text-left hover:bg-sunken"
    >{@label}</button>
    """
  end

  attr :comment, :map, required: true
  attr :current_user, :map, default: nil
  attr :owner?, :boolean, default: false

  defp comment(assigns) do
    assigns =
      assign(
        assigns,
        :can_delete,
        assigns.current_user &&
          (assigns.owner? || assigns.current_user.id == assigns.comment.user_id)
      )

    ~H"""
    <div class="group flex gap-3" id={"c-#{@comment.id}"}>
      <.link navigate={~p"/#{@comment.user.username}"} class="shrink-0"><.avatar
        user={@comment.user}
        size="sm"
      /></.link>
      <div class="min-w-0 flex-1">
        <p class="rich break-words whitespace-pre-line">
          <.link navigate={~p"/#{@comment.user.username}"} class="mr-1 font-semibold">{@comment.user.username}</.link>{rich(
            @comment.body
          )}
        </p>
        <p class="mt-1 flex flex-wrap gap-3 text-xs font-semibold text-muted">
          <span :if={@comment.pinned_at} class="flex items-center gap-0.5 text-ink"><.icon
            name="hero-bookmark-solid"
            class="size-3"
          /> Pinned</span>
          <time class="font-normal" datetime={DateTime.to_iso8601(@comment.inserted_at)}>{ago(
            @comment.inserted_at
          )}</time>
          <span :if={@comment.likes_count > 0}>{pluralize(@comment.likes_count, "like", "likes")}</span>
          <button
            :if={@current_user}
            type="button"
            phx-click="reply"
            phx-value-id={@comment.id}
            class="cursor-pointer"
          >Reply</button>
          <button
            :if={@owner? && is_nil(@comment.parent_id)}
            type="button"
            phx-click="pin_comment"
            phx-value-id={@comment.id}
            class="cursor-pointer opacity-0 group-hover:opacity-100 focus:opacity-100"
          >
            {if @comment.pinned_at, do: "Unpin", else: "Pin"}
          </button>
          <button
            :if={@can_delete}
            type="button"
            phx-click="delete_comment"
            phx-value-id={@comment.id}
            data-confirm="Delete this comment?"
            class="cursor-pointer opacity-0 group-hover:opacity-100 focus:opacity-100"
          >Delete</button>
          <.link
            :if={@current_user && @current_user.id != @comment.user_id}
            navigate={~p"/report/comment/#{@comment.id}?#{%{return_to: ~p"/p/#{@comment.post_id}"}}"}
            id={"report-comment-#{@comment.id}"}
            class="opacity-0 group-hover:opacity-100 focus:opacity-100"
          >Report</.link>
        </p>
      </div>
      <button
        :if={@current_user}
        type="button"
        phx-click={if(@comment.liked_by_viewer, do: "unlike_comment", else: "like_comment")}
        phx-value-id={@comment.id}
        class={[
          "mt-1 shrink-0 cursor-pointer self-start",
          @comment.liked_by_viewer && "text-heart",
          !@comment.liked_by_viewer && "text-muted"
        ]}
        aria-label={if(@comment.liked_by_viewer, do: "Unlike comment", else: "Like comment")}
      >
        <.icon
          name={if(@comment.liked_by_viewer, do: "hero-heart-solid", else: "hero-heart")}
          class="size-3.5"
        />
      </button>
    </div>
    """
  end
end
