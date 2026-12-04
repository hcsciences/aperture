defmodule ApertureWeb.ReelsLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Posts, Social}
  alias Aperture.Posts.Post
  alias ApertureWeb.Live.PostActions

  @page 8

  @impl true
  def mount(params, _session, socket) do
    viewer = viewer(socket)

    first =
      with id when is_binary(id) <- params["id"],
           {:ok, %Post{kind: "reel"} = p} <- Posts.get_visible_post(viewer, id) do
        p
      else
        _ -> nil
      end

    posts = Posts.reels_feed(viewer, limit: @page)
    posts = if first, do: [first | Enum.reject(posts, &(&1.id == first.id))], else: posts

    {:ok,
     socket
     |> assign(:page_title, "Reels")
     |> assign(:start_id, first && first.id)
     |> assign(:cursor, if(length(posts) >= @page, do: Posts.cursor_for(posts)))
     |> assign(:empty?, posts == [])
     |> stream(:posts, posts)}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user

  @impl true
  def handle_event("post:" <> _ = event, params, socket),
    do: PostActions.handle(event, params, socket)

  def handle_event("reel:viewed", %{"id" => id}, socket) do
    with {:ok, post} <- Posts.get_visible_post(viewer(socket), id), do: Posts.record_view(post)
    {:noreply, socket}
  end

  def handle_event("load_more", _, %{assigns: %{cursor: nil}} = socket), do: {:noreply, socket}

  def handle_event("load_more", _, socket) do
    posts = Posts.reels_feed(viewer(socket), limit: @page, cursor: socket.assigns.cursor)

    {:noreply,
     socket
     |> stream(:posts, posts)
     |> assign(:cursor, if(length(posts) == @page, do: Posts.cursor_for(posts)))}
  end

  def handle_event("follow", %{"username" => name}, socket) do
    with %{} = me <- viewer(socket), %{} = u <- Accounts.get_user_by_username(name) do
      Social.follow(me, u)
      {:noreply, put_flash(socket, :info, "Following #{u.username}.")}
    else
      _ -> {:noreply, push_navigate(socket, to: ~p"/accounts/login")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={:reels}
      mode={:full}
      share_post={@share_post}
    >
      <div :if={@empty?} class="pt-10">
        <.empty_state icon="hero-film" title="No reels yet">
          Short videos from people you can see will play here.
          <.link
            :if={@current_scope}
            navigate={~p"/create?type=reel"}
            class="font-semibold text-action"
          >Make a reel</.link>
        </.empty_state>
      </div>
      <div
        id="reels"
        phx-hook="Reels"
        phx-update="stream"
        data-start-id={@start_id}
        phx-viewport-bottom={@cursor && "load_more"}
        class="no-scrollbar h-[calc(100dvh-7rem)] snap-y snap-mandatory overflow-y-auto md:h-dvh"
      >
        <section
          :for={{dom_id, post} <- @streams.posts}
          id={dom_id}
          data-reel-id={post.id}
          class="flex h-full snap-start snap-always items-center justify-center md:py-4"
          aria-label={"Reel by #{post.user.username}"}
        >
          <div
            class="relative h-full max-w-full overflow-hidden bg-black md:rounded-lg"
            style="aspect-ratio: 9 / 16"
          >
            <% video = Enum.find(post.media, &(&1.kind == "video")) || hd(post.media) %>
            <video
              :if={video.kind == "video"}
              src={Aperture.Media.url(video.path)}
              poster={Aperture.Media.poster_url(video)}
              class="h-full w-full object-cover"
              loop
              playsinline
              muted
              preload="metadata"
              aria-label={video.alt_text || "Reel video"}
            />
            <img
              :if={video.kind == "image"}
              src={Aperture.Media.display_url(video)}
              alt={video.alt_text || ""}
              class="h-full w-full object-cover"
            />

            <.date_stamp
              at={post.display_at}
              scheduled={Post.scheduled?(post)}
              class="absolute top-4 left-4"
            />
            <button
              type="button"
              data-mute
              data-state="muted"
              class="group absolute top-3 right-3 grid size-9 cursor-pointer place-items-center rounded-full bg-black/50 text-white"
              aria-label="Toggle sound"
            >
              <.icon name="hero-speaker-x-mark" class="size-5 group-data-[state=sound]:hidden" />
              <.icon name="hero-speaker-wave" class="hidden size-5 group-data-[state=sound]:block" />
            </button>

            <div class="pointer-events-none absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/70 to-transparent px-4 pt-16 pb-4 pr-16 text-white">
              <div class="pointer-events-auto flex items-center gap-2 text-sm">
                <.link navigate={~p"/#{post.user.username}"} class="flex items-center gap-2"><.avatar
                  user={post.user}
                  size="sm"
                /><.username user={post.user} /></.link>
                <button
                  :if={@current_scope && @current_scope.user.id != post.user_id}
                  type="button"
                  phx-click="follow"
                  phx-value-username={post.user.username}
                  class="cursor-pointer rounded-md px-2 py-0.5 text-xs font-semibold ring-1 ring-white/70"
                >Follow</button>
              </div>
              <p
                :if={post.caption}
                class="rich pointer-events-auto mt-2 line-clamp-2 text-sm [&_a]:!text-white [&_a]:font-semibold"
              >
                {rich(post.caption)}
              </p>
              <p class="mt-2 flex items-center gap-1.5 text-xs opacity-90">
                <.icon name="hero-musical-note-mini" class="size-3.5" />{post.audio_name ||
                  "Original audio"}
              </p>
            </div>

            <div class="absolute right-2 bottom-4 flex flex-col items-center gap-4 text-white">
              <button
                type="button"
                phx-click={if(post.liked_by_viewer, do: "post:unlike", else: "post:like")}
                phx-value-id={post.id}
                class="flex cursor-pointer flex-col items-center text-xs font-semibold"
                aria-label={if(post.liked_by_viewer, do: "Unlike", else: "Like")}
              >
                <.icon
                  name={if(post.liked_by_viewer, do: "hero-heart-solid", else: "hero-heart")}
                  class={["size-7 drop-shadow", post.liked_by_viewer && "text-heart"]}
                />
                <span :if={!post.hide_like_count}>{count(post.likes_count)}</span>
              </button>
              <.link
                navigate={~p"/reel/#{post.id}"}
                class="flex flex-col items-center text-xs font-semibold"
                aria-label="Comments"
              >
                <.icon name="hero-chat-bubble-oval-left" class="size-7 drop-shadow" /><span>{count(
                  post.comments_count
                )}</span>
              </.link>
              <button
                type="button"
                phx-click="post:share"
                phx-value-id={post.id}
                class="cursor-pointer"
                aria-label="Share"
              ><.icon name="hero-paper-airplane" class="size-7 -rotate-12 drop-shadow" /></button>
              <button
                type="button"
                phx-click={if(post.saved_by_viewer, do: "post:unsave", else: "post:save")}
                phx-value-id={post.id}
                class="cursor-pointer"
                aria-label="Save"
              >
                <.icon
                  name={if(post.saved_by_viewer, do: "hero-bookmark-solid", else: "hero-bookmark")}
                  class="size-7 drop-shadow"
                />
              </button>
            </div>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
