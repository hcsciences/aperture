defmodule ApertureWeb.EditPostLive do
  use ApertureWeb, :live_view

  alias Aperture.{Media, Posts}
  alias Aperture.Posts.Post

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_scope.user

    case Posts.get_own_post(user, id) do
      {:ok, post} ->
        {:ok,
         socket
         |> assign(:page_title, "Edit post")
         |> assign(:post, post)
         |> assign(:form, to_form(params_for(post), as: :post))
         |> assign(:preview_at, post.display_at)
         |> allow_upload(:cover,
           accept: ~w(.jpg .jpeg .png .webp),
           max_entries: 1,
           max_file_size: Media.max_image_bytes()
         )}

      _ ->
        {:ok, socket |> put_flash(:error, "Post not found.") |> push_navigate(to: ~p"/")}
    end
  end

  defp params_for(post) do
    %{
      "caption" => post.caption || "",
      "location" => post.location || "",
      "audio_name" => post.audio_name || "",
      "tagged" => Enum.map_join(post.tags, ", ", & &1.user.username),
      "status" => post.status,
      "display_at" =>
        post.display_at
        |> DateTime.truncate(:second)
        |> DateTime.to_naive()
        |> NaiveDateTime.to_iso8601()
        |> String.slice(0, 16),
      "display_utc" => DateTime.to_iso8601(post.display_at),
      "timezone_offset_minutes" => "0",
      "hide_like_count" => to_string(post.hide_like_count),
      "comments_disabled" => to_string(post.comments_disabled)
    }
    |> Map.merge(Map.new(post.media, &{"alt_#{&1.id}", &1.alt_text || ""}))
  end

  @impl true
  def handle_event("validate", %{"post" => params}, socket) do
    {:noreply,
     socket
     |> assign(:form, to_form(params, as: :post))
     |> assign(:preview_at, parse_at(params) || socket.assigns.post.display_at)}
  end

  def handle_event("save", %{"post" => params}, socket) do
    user = socket.assigns.current_scope.user
    post = socket.assigns.post

    attrs = %{
      "caption" => params["caption"],
      "location" => blank(params["location"]),
      "audio_name" => blank(params["audio_name"]),
      "status" => params["status"],
      "hide_like_count" => params["hide_like_count"] == "true",
      "comments_disabled" => params["comments_disabled"] == "true",
      "tagged_usernames" =>
        params["tagged"] |> to_string() |> String.split([",", " "], trim: true),
      "alt_texts" => Enum.map(post.media, &(params["alt_#{&1.id}"] || ""))
    }

    attrs = if at = parse_at(params), do: Map.put(attrs, "display_at", at), else: attrs

    consume_uploaded_entries(socket, :cover, fn %{path: path}, _ ->
      video = Enum.find(post.media, &(&1.kind == "video"))
      {:ok, video && Media.set_video_poster(video, {:file, path})}
    end)

    case Posts.update_post(user, post, attrs) do
      {:ok, post} ->
        msg =
          if Post.scheduled?(post),
            do: "Saved. Scheduled for #{long_datetime(post.display_at)}.",
            else: "Saved."

        {:noreply, socket |> put_flash(:info, msg) |> push_navigate(to: post_path(post))}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           ApertureWeb.Api.Executor.error(cs) |> elem(2) |> Map.get(:message)
         )}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, to_string(reason))}
    end
  end

  def handle_event("delete", _, socket) do
    {:ok, _} = Posts.delete_post(socket.assigns.current_scope.user, socket.assigns.post)

    {:noreply,
     socket
     |> put_flash(:info, "Post deleted.")
     |> push_navigate(to: ~p"/#{socket.assigns.current_scope.user.username}")}
  end

  # The datetime-local input carries local wall time; the offset comes from the browser.
  # When the field is unchanged we keep the stored UTC instant exactly.
  defp parse_at(params) do
    original = params["display_utc"] && params["display_utc"]
    offset = String.to_integer(params["timezone_offset_minutes"] || "0")

    with v when is_binary(v) and v != "" <- params["display_at"],
         {:ok, dt} <- Posts.parse_datetime(v, offset) do
      if params["display_touched"] == "true" or is_nil(original),
        do: dt,
        else: parse_utc(original)
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp parse_utc(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp blank(nil), do: nil
  defp blank(s), do: if(String.trim(s) == "", do: nil, else: String.trim(s))

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :now, DateTime.utc_now())

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} mode={:narrow}>
      <div class="px-4 pt-4 sm:px-0">
        <div class="flex items-center justify-between">
          <h1 class="text-xl font-bold tracking-tight">Edit post</h1>
          <.link navigate={post_path(@post)} class="text-sm font-semibold text-action">Cancel</.link>
        </div>

        <.form
          for={@form}
          id="edit-form"
          phx-change="validate"
          phx-submit="save"
          phx-hook="EditDate"
          class="mt-5 space-y-6"
        >
          <input
            type="hidden"
            name="post[timezone_offset_minutes]"
            value={@form[:timezone_offset_minutes].value}
            data-tz-offset
          />
          <input type="hidden" name="post[display_utc]" value={@form[:display_utc].value} />
          <input
            type="hidden"
            name="post[display_touched]"
            value={@form.params["display_touched"] || "false"}
            data-touched
          />

          <div class="no-scrollbar flex gap-3 overflow-x-auto">
            <div :for={m <- @post.media} class="w-36 shrink-0">
              <img
                src={Media.thumb_url(m) || ""}
                alt=""
                class="aspect-[3/4] w-full rounded-lg bg-sunken object-cover"
              />
              <input
                name={"post[alt_#{m.id}]"}
                value={@form.params["alt_#{m.id}"]}
                placeholder="Alt text"
                maxlength="1000"
                class="mt-1.5 block w-full rounded-md border-0 bg-sunken px-2 py-1 text-xs ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
                aria-label="Alt text"
              />
            </div>
          </div>

          <div :if={@post.kind == "reel"} class="text-sm">
            <label class="font-semibold text-muted" for={@uploads.cover.ref}>Cover image</label>
            <.live_file_input upload={@uploads.cover} class="mt-1 block text-sm" />
          </div>

          <div>
            <.input field={@form[:caption]} type="textarea" label="Caption" maxlength="2200" rows="4" />
            <.input field={@form[:location]} label="Location" maxlength="120" />
            <.input
              field={@form[:tagged]}
              label="Tagged people"
              placeholder="usernames, separated by commas"
            />
            <.input :if={@post.kind == "reel"} field={@form[:audio_name]} label="Audio" />
          </div>

          <section aria-labelledby="date-heading" class="rounded-xl bg-surface p-4 ring-1 ring-line">
            <div class="flex items-start justify-between gap-4">
              <div>
                <h2 id="date-heading" class="font-semibold">Display date</h2>
                <p class="mt-0.5 text-sm text-muted">
                  Posted {long_datetime(@post.inserted_at)}. Move it anywhere in time.
                </p>
              </div>
              <div class="flex h-10 min-w-28 items-center justify-end rounded-md bg-[#121317] px-3">
                <.date_stamp at={@preview_at} scheduled={DateTime.compare(@preview_at, @now) == :gt} />
              </div>
            </div>
            <div class="mt-4">
              <.input
                field={@form[:display_at]}
                type="datetime-local"
                label="Date and time (your local time)"
                step="60"
              />
            </div>
            <.input
              field={@form[:status]}
              type="select"
              label="Status"
              options={[
                {"Published", "published"},
                {"Draft (only you)", "draft"},
                {"Archived (hidden from profile)", "archived"}
              ]}
            />
          </section>

          <section class="rounded-xl bg-surface p-4 ring-1 ring-line">
            <.input field={@form[:hide_like_count]} type="checkbox" label="Hide like count" />
            <.input field={@form[:comments_disabled]} type="checkbox" label="Turn off commenting" />
          </section>

          <div class="flex gap-3 pb-6">
            <.button
              type="button"
              variant="danger"
              phx-click="delete"
              data-confirm="Delete this post? This can't be undone."
            >Delete</.button>
            <.button variant="primary" class="flex-1" phx-disable-with="Saving…">Save</.button>
          </div>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
