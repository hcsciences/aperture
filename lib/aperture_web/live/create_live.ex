defmodule ApertureWeb.CreateLive do
  use ApertureWeb, :live_view

  alias Aperture.{Media, Posts, Stories}

  @image_exts ~w(.jpg .jpeg .png .webp .gif .heic .heif .avif)
  @video_exts ~w(.mp4 .mov .webm .m4v)

  @impl true
  def mount(params, _session, socket) do
    type = if params["type"] in ~w(post reel story), do: params["type"], else: "post"

    {:ok,
     socket
     |> assign(:page_title, "Create")
     |> assign(:form, to_form(default_params(), as: :post))
     |> assign(:preview_at, nil)
     |> assign(:busy, false)
     |> setup_type(type)}
  end

  defp default_params do
    %{
      "caption" => "",
      "location" => "",
      "tagged" => "",
      "audio_name" => "",
      "when" => "now",
      "display_at" => "",
      "timezone_offset_minutes" => "0",
      "hide_like_count" => "false",
      "comments_disabled" => "false",
      "audience" => "everyone",
      "link_url" => ""
    }
  end

  defp setup_type(socket, type) do
    {accept, max_entries, max_size} =
      case type do
        "post" -> {@image_exts ++ @video_exts, 20, Media.max_video_bytes()}
        "reel" -> {@video_exts, 1, Media.max_video_bytes()}
        "story" -> {@image_exts ++ @video_exts, 1, Media.max_video_bytes()}
      end

    socket =
      if socket.assigns[:uploads][:media] do
        Enum.reduce(
          socket.assigns.uploads.media.entries,
          socket,
          &cancel_upload(&2, :media, &1.ref)
        )
      else
        socket
      end

    socket
    |> assign(:type, type)
    |> allow_upload(:media,
      accept: accept,
      max_entries: max_entries,
      max_file_size: max_size,
      chunk_size: 256_000
    )
  end

  @impl true
  def handle_params(%{"type" => type}, _uri, socket) when type in ~w(post reel story) do
    if type != socket.assigns.type,
      do: {:noreply, setup_type(socket, type)},
      else: {:noreply, socket}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  ## Events

  @impl true
  def handle_event("validate", %{"post" => params}, socket) do
    {:noreply,
     socket
     |> assign(:form, to_form(params, as: :post))
     |> assign(:preview_at, preview_at(params))}
  end

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_entry", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :media, ref)}

  def handle_event("save", %{"post" => params} = all, socket) do
    user = socket.assigns.current_scope.user
    draft? = all["intent"] == "draft"

    cond do
      socket.assigns.uploads.media.entries == [] ->
        {:noreply, put_flash(socket, :error, "Add a photo or video first.")}

      params["when"] == "pick" and is_nil(preview_at(params)) ->
        {:noreply, put_flash(socket, :error, "Choose a date and time, or switch to Now.")}

      true ->
        alts = socket.assigns.uploads.media.entries |> Enum.map(&(params["alt_#{&1.ref}"] || ""))

        results =
          consume_uploaded_entries(socket, :media, fn %{path: path}, _entry ->
            {:ok, Media.ingest(user, {:file, path})}
          end)

        case Enum.split_with(results, &match?({:ok, _}, &1)) do
          {oks, []} ->
            assets = Enum.map(oks, fn {:ok, a} -> a end)
            publish(socket, user, assets, alts, params, draft?)

          {oks, [{:error, reason} | _]} ->
            Enum.each(oks, fn {:ok, a} -> Media.delete_asset(a) end)
            {:noreply, put_flash(socket, :error, "Couldn't process a file: #{reason}")}
        end
    end
  end

  defp publish(socket, user, assets, alts, params, draft?) do
    display_at = if params["when"] == "pick", do: preview_at(params), else: nil

    result =
      case socket.assigns.type do
        "story" ->
          Stories.create_story(user, %{
            "media_id" => hd(assets).id,
            "caption" => blank(params["caption"]),
            "link_url" => blank(params["link_url"]),
            "audience" => params["audience"],
            "display_at" => display_at
          })

        type ->
          Posts.create_post(user, %{
            "media_ids" => Enum.map(assets, & &1.id),
            "kind" => if(type == "reel", do: "reel"),
            "caption" => blank(params["caption"]),
            "location" => blank(params["location"]),
            "audio_name" =>
              if(type == "reel", do: blank(params["audio_name"]) || "Original audio"),
            "display_at" => display_at,
            "status" => if(draft?, do: "draft", else: "published"),
            "hide_like_count" => params["hide_like_count"] == "true",
            "comments_disabled" => params["comments_disabled"] == "true",
            "tagged_usernames" => parse_tags(params["tagged"]),
            "alt_texts" => alts
          })
      end

    case result do
      {:ok, %Aperture.Stories.Story{} = story} ->
        msg =
          if DateTime.compare(story.display_at, DateTime.utc_now()) == :gt,
            do: "Story scheduled.",
            else: "Story shared."

        {:noreply, socket |> put_flash(:info, msg) |> push_navigate(to: ~p"/#{user.username}")}

      {:ok, post} ->
        msg =
          cond do
            draft? ->
              "Draft saved."

            Aperture.Posts.Post.scheduled?(post) ->
              "Scheduled for #{ApertureWeb.UI.long_datetime(post.display_at)}."

            true ->
              "Shared."
          end

        to =
          if draft? or Aperture.Posts.Post.scheduled?(post),
            do: ~p"/studio",
            else: ApertureWeb.UI.post_path(post)

        {:noreply, socket |> put_flash(:info, msg) |> push_navigate(to: to)}

      {:error, %Ecto.Changeset{} = cs} ->
        Enum.each(assets, &Media.delete_asset/1)

        {:noreply,
         put_flash(
           socket,
           :error,
           ApertureWeb.Api.Executor.error(cs) |> elem(2) |> Map.get(:message)
         )}

      {:error, reason} ->
        Enum.each(assets, &Media.delete_asset/1)
        {:noreply, put_flash(socket, :error, to_string(reason))}
    end
  end

  defp preview_at(%{"when" => "pick", "display_at" => value} = params)
       when value not in [nil, ""] do
    offset = String.to_integer(params["timezone_offset_minutes"] || "0")

    case Posts.parse_datetime(value, offset) do
      {:ok, dt} -> dt
      :error -> nil
    end
  rescue
    _ -> nil
  end

  defp preview_at(_), do: nil

  defp parse_tags(nil), do: []

  defp parse_tags(s),
    do: s |> String.split([",", " "], trim: true) |> Enum.map(&String.trim_leading(&1, "@"))

  defp blank(nil), do: nil
  defp blank(s), do: if(String.trim(s) == "", do: nil, else: String.trim(s))

  defp error_to_string(:too_large), do: "That file is too large."
  defp error_to_string(:too_many_files), do: "That's too many files."
  defp error_to_string(:not_accepted), do: "That file type isn't supported here."
  defp error_to_string(other), do: to_string(other)

  defp video?(entry),
    do:
      String.starts_with?(entry.client_type || "", "video") or
        Path.extname(entry.client_name) in @video_exts

  ## Render

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:now, DateTime.utc_now())
      |> assign(:when_mode, assigns.form[:when].value)

    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={:create}
      mode={:narrow}
    >
      <div class="px-4 pt-4 sm:px-0">
        <div class="flex items-center justify-between">
          <h1 class="text-xl font-bold tracking-tight">Create</h1>
          <nav
            class="flex rounded-lg bg-sunken p-0.5 text-sm font-semibold"
            aria-label="What to create"
          >
            <.link
              :for={{t, label} <- [{"post", "Post"}, {"reel", "Reel"}, {"story", "Story"}]}
              patch={~p"/create?type=#{t}"}
              class={[
                "rounded-md px-3.5 py-1.5",
                @type == t && "bg-surface shadow-sm",
                @type != t && "text-muted"
              ]}
              aria-current={@type == t && "page"}
            >{label}</.link>
          </nav>
        </div>

        <.form
          for={@form}
          id="create-form"
          phx-change="validate"
          phx-submit="save"
          phx-hook="TzOffset"
          class="mt-5 space-y-6"
        >
          <input
            type="hidden"
            name="post[timezone_offset_minutes]"
            value={@form[:timezone_offset_minutes].value}
            data-tz-offset
          />

          <section aria-label="Media">
            <label
              for={@uploads.media.ref}
              phx-drop-target={@uploads.media.ref}
              class={[
                "flex cursor-pointer flex-col items-center justify-center rounded-xl border-2 border-dashed border-line px-6 text-center transition-colors hover:border-action",
                @uploads.media.entries == [] && "py-14",
                @uploads.media.entries != [] && "py-5"
              ]}
            >
              <.icon
                name={if(@type == "reel", do: "hero-film", else: "hero-photo")}
                class="size-10 text-muted"
              />
              <span class="mt-2 font-semibold">
                <%= case @type do %>
                  <% "reel" -> %>
                    Choose a video
                  <% "story" -> %>
                    Choose a photo or video
                  <% _ -> %>
                    {if @uploads.media.entries == [], do: "Choose photos or videos", else: "Add more"}
                <% end %>
              </span>
              <span class="mt-1 text-sm text-muted">
                {if @type == "post",
                  do: "Up to 20 items. Drag to drop here.",
                  else: "Drag to drop here."}
              </span>
              <.live_file_input upload={@uploads.media} class="sr-only" />
            </label>
            <p :for={err <- upload_errors(@uploads.media)} class="mt-2 text-sm text-heart">
              {error_to_string(err)}
            </p>

            <ul :if={@uploads.media.entries != []} class="mt-4 space-y-3" id="upload-list">
              <li :for={entry <- @uploads.media.entries} class="flex gap-3" id={"entry-#{entry.ref}"}>
                <div class="relative size-20 shrink-0 overflow-hidden rounded-lg bg-sunken">
                  <.live_img_preview
                    :if={!video?(entry)}
                    entry={entry}
                    class="h-full w-full object-cover"
                  />
                  <div :if={video?(entry)} class="grid h-full w-full place-items-center">
                    <.icon name="hero-film" class="size-7 text-muted" />
                  </div>
                  <div class="absolute inset-x-0 bottom-0 h-1 bg-black/20">
                    <div class="h-full bg-action transition-all" style={"width: #{entry.progress}%"} />
                  </div>
                </div>
                <div class="min-w-0 flex-1">
                  <div class="flex items-center justify-between gap-2 text-sm">
                    <span class="truncate">{entry.client_name}</span>
                    <button
                      type="button"
                      phx-click="cancel_entry"
                      phx-value-ref={entry.ref}
                      class="cursor-pointer text-muted hover:text-heart"
                      aria-label={"Remove #{entry.client_name}"}
                    >
                      <.icon name="hero-x-mark" class="size-5" />
                    </button>
                  </div>
                  <input
                    :if={@type != "story"}
                    name={"post[alt_#{entry.ref}]"}
                    value={@form.params["alt_#{entry.ref}"]}
                    placeholder="Alt text: describe this for people who can't see it"
                    maxlength="1000"
                    class="mt-1.5 block w-full rounded-lg border-0 bg-sunken px-3 py-1.5 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
                    aria-label={"Alt text for #{entry.client_name}"}
                  />
                  <p
                    :for={err <- upload_errors(@uploads.media, entry)}
                    class="mt-1 text-xs text-heart"
                  >
                    {error_to_string(err)}
                  </p>
                </div>
              </li>
            </ul>
          </section>

          <section aria-label="Details" class="space-y-1">
            <.input
              field={@form[:caption]}
              type="textarea"
              label={if(@type == "story", do: "Caption", else: "Caption")}
              placeholder={
                if(@type == "story",
                  do: "Add text to your story…",
                  else: "Write a caption… #hashtags and @mentions work"
                )
              }
              maxlength={if(@type == "story", do: "500", else: "2200")}
              rows="4"
            />
            <%= if @type == "story" do %>
              <.input field={@form[:link_url]} type="url" label="Link sticker" placeholder="https://" />
              <.input
                field={@form[:audience]}
                type="select"
                label="Who can see this"
                options={[
                  {"Everyone who can see your stories", "everyone"},
                  {"Close Friends only", "close_friends"}
                ]}
              />
            <% else %>
              <.input
                field={@form[:location]}
                label="Location"
                placeholder="Add location"
                maxlength="120"
              />
              <.input
                field={@form[:tagged]}
                label="Tag people"
                placeholder="usernames, separated by commas"
                autocapitalize="none"
              />
              <.input
                :if={@type == "reel"}
                field={@form[:audio_name]}
                label="Audio"
                placeholder="Original audio"
              />
            <% end %>
          </section>

          <section aria-labelledby="when-heading" class="rounded-xl bg-surface p-4 ring-1 ring-line">
            <div class="flex items-start justify-between gap-4">
              <div>
                <h2 id="when-heading" class="font-semibold">When should it show?</h2>
                <p class="mt-0.5 text-sm text-muted">
                  Pick any date: a past one places it back in time, a future one schedules it.
                </p>
              </div>
              <div
                class="flex h-10 min-w-28 items-center justify-end rounded-md bg-[#121317] px-3"
                aria-live="polite"
              >
                <.date_stamp
                  at={@preview_at || @now}
                  scheduled={@preview_at != nil and DateTime.compare(@preview_at, @now) == :gt}
                />
              </div>
            </div>
            <div class="mt-4 flex flex-wrap gap-2" role="radiogroup" aria-label="Display date">
              <label
                :for={{v, label} <- [{"now", "Now"}, {"pick", "Pick a date"}]}
                class={[
                  "cursor-pointer rounded-full px-4 py-1.5 text-sm font-semibold ring-1",
                  @when_mode == v && "bg-ink text-paper ring-ink",
                  @when_mode != v && "ring-line"
                ]}
              >
                <input
                  type="radio"
                  name="post[when]"
                  value={v}
                  checked={@when_mode == v}
                  class="sr-only"
                />{label}
              </label>
            </div>
            <div :if={@when_mode == "pick"} class="mt-4">
              <.input
                field={@form[:display_at]}
                type="datetime-local"
                label="Date and time (your local time)"
                step="60"
              />
              <p :if={@preview_at} class="text-sm text-muted">
                <%= if DateTime.compare(@preview_at, @now) == :gt do %>
                  Only you will see it until {long_datetime(@preview_at)}.
                <% else %>
                  It will appear as posted on {long_date(@preview_at)}{if @type == "story",
                    do: " and go straight to your story archive if that's more than a day ago",
                    else: ""}.
                <% end %>
              </p>
            </div>
          </section>

          <section
            :if={@type != "story"}
            aria-label="Advanced settings"
            class="rounded-xl bg-surface p-4 ring-1 ring-line"
          >
            <.input
              field={@form[:hide_like_count]}
              type="checkbox"
              label="Hide like count"
              hint="Only you will see the total number of likes."
            />
            <.input
              field={@form[:comments_disabled]}
              type="checkbox"
              label="Turn off commenting"
              hint="You can change this later from the post's menu."
            />
          </section>

          <div class="flex gap-3 pb-6">
            <.button
              :if={@type != "story"}
              type="submit"
              name="intent"
              value="draft"
              class="flex-1"
              phx-disable-with="Saving…"
            >Save draft</.button>
            <.button
              type="submit"
              name="intent"
              value="publish"
              variant="primary"
              class="flex-[2]"
              phx-disable-with="Uploading…"
            >
              <%= cond do %>
                <% @preview_at && DateTime.compare(@preview_at, @now) == :gt -> %>
                  Schedule
                <% @preview_at -> %>
                  Share with this date
                <% @type == "story" -> %>
                  Share to story
                <% true -> %>
                  Share
              <% end %>
            </.button>
          </div>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
