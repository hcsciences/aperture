defmodule ApertureWeb.ReportLive do
  @moduledoc """
  Reporting a post, comment, story, message or account to the server's admins:
  pick a reason, add a note if you like, send. Offers to block the account too.
  """
  use ApertureWeb, :live_view

  alias Aperture.{Moderation, Social}
  alias Aperture.Moderation.Report

  @impl true
  def mount(%{"type" => type, "id" => id} = params, _session, socket) do
    me = socket.assigns.current_scope.user

    with true <- type in Report.subject_types(),
         {int, ""} <- Integer.parse(id) do
      {:ok,
       assign(socket,
         page_title: "Report",
         type: type,
         id: int,
         return_to: safe_return(params["return_to"]),
         sent: nil,
         form: to_form(%{"reason" => nil, "details" => ""}, as: :report),
         me: me
       )}
    else
      _ -> {:ok, socket |> put_flash(:error, "Nothing to report there.") |> redirect(to: ~p"/")}
    end
  end

  # Only paths on this site, so the link can't send anyone elsewhere.
  defp safe_return("/" <> rest = path) do
    if String.starts_with?(rest, ["/", "\\"]), do: "/", else: path
  end

  defp safe_return(_), do: "/"

  @impl true
  def handle_event("send", %{"report" => params}, socket) do
    attrs = %{
      "subject_type" => socket.assigns.type,
      "subject_id" => socket.assigns.id,
      "reason" => params["reason"],
      "details" => params["details"]
    }

    case Moderation.report(socket.assigns.me, attrs) do
      {:ok, report} ->
        {:noreply, assign(socket, :sent, Aperture.Repo.preload(report, :subject_user))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Choose a reason.")}

      {:error, message} when is_binary(message) ->
        {:noreply, put_flash(socket, :error, message)}

      {:error, _} ->
        {:noreply,
         socket |> put_flash(:error, "That's no longer available.") |> push_navigate(to: ~p"/")}
    end
  end

  def handle_event("block", _, socket) do
    user = socket.assigns.sent.subject_user
    {:ok, _} = Social.block(socket.assigns.me, user)

    {:noreply,
     socket
     |> put_flash(:info, "Blocked #{user.username}.")
     |> push_navigate(to: ~p"/")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav}>
      <div class="mx-auto max-w-md px-4 pt-6 sm:px-0">
        <%= if @sent do %>
          <div id="report-sent" class="rounded-2xl bg-surface p-6 ring-1 ring-line">
            <h1 class="text-xl font-bold tracking-tight">Thanks for telling us</h1>
            <p class="mt-2 text-sm text-muted">
              The admins of this server will look at it. @{@sent.subject_user.username} won't know you
              reported them.
            </p>
            <div class="mt-6 flex flex-wrap gap-2">
              <.button
                :if={@sent.subject_user_id != @me.id}
                id="block-after-report"
                variant="danger"
                phx-click="block"
                data-confirm={"Block @#{@sent.subject_user.username}? They won't be able to find your profile, posts or stories, or message you."}
              >Block @{@sent.subject_user.username}</.button>
              <.button navigate={@return_to}>Done</.button>
            </div>
          </div>
        <% else %>
          <h1 class="text-xl font-bold tracking-tight">Report this {noun(@type)}</h1>
          <p class="mt-1 text-sm text-muted">
            Your report goes to this server's admins. The person you report isn't told who reported them.
          </p>
          <.form for={@form} id="report-form" phx-submit="send" class="mt-5">
            <fieldset class="divide-y divide-line rounded-xl ring-1 ring-line">
              <legend class="sr-only">Why are you reporting it?</legend>
              <label
                :for={reason <- Report.reasons()}
                class="flex cursor-pointer items-center gap-3 px-4 py-3 text-sm has-[:checked]:font-semibold"
              >
                <input
                  type="radio"
                  name="report[reason]"
                  value={reason}
                  id={"reason-#{reason}"}
                  class="accent-ink"
                />
                {Report.reason_label(reason)}
              </label>
            </fieldset>
            <div class="mt-4">
              <.input
                field={@form[:details]}
                type="textarea"
                label="Anything else? (optional)"
                maxlength="1000"
              />
            </div>
            <div class="flex gap-2">
              <.button variant="primary" id="send-report">Send report</.button>
              <.button navigate={@return_to}>Cancel</.button>
            </div>
          </.form>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp noun("user"), do: "account"
  defp noun(type), do: type
end
