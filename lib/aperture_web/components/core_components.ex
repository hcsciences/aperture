defmodule ApertureWeb.CoreComponents do
  @moduledoc """
  Core UI building blocks (flash, buttons, inputs, headers, tables, icons),
  styled with Aperture's own Tailwind tokens (see assets/css/app.css).
  """
  use Phoenix.Component
  use Gettext, backend: ApertureWeb.Gettext

  alias Phoenix.LiveView.JS

  @doc "Renders flash notices."
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"
  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      role="alert"
      class="fixed top-4 left-1/2 z-[60] w-[min(92vw,26rem)] -translate-x-1/2"
      {@rest}
    >
      <div class={[
        "flex items-start gap-3 rounded-2xl px-4 py-3 text-sm shadow-lg ring-1",
        @kind == :info && "bg-ink text-paper ring-ink/10",
        @kind == :error && "bg-heart text-white ring-heart/20"
      ]}>
        <.icon :if={@kind == :info} name="hero-check-circle" class="mt-0.5 size-5 shrink-0" />
        <.icon :if={@kind == :error} name="hero-exclamation-circle" class="mt-0.5 size-5 shrink-0" />
        <div class="min-w-0 flex-1">
          <p :if={@title} class="font-semibold">{@title}</p>
          <p>{msg}</p>
        </div>
        <button
          type="button"
          class="shrink-0 cursor-pointer opacity-70 hover:opacity-100"
          aria-label={gettext("close")}
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>
    </div>
    """
  end

  @doc """
  Renders a button (or a link styled as one when given href/navigate/patch).

  Variants: `primary` (filled), `secondary` (sunken), `ghost`, `danger`.
  """
  attr :rest, :global,
    include: ~w(href navigate patch method download name value disabled type form)

  attr :class, :any, default: nil
  attr :variant, :string, default: "secondary", values: ~w(primary secondary ghost danger)
  attr :size, :string, default: "md", values: ~w(sm md)
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    assigns =
      assign(assigns, :classes, [
        "inline-flex items-center justify-center gap-1.5 rounded-lg font-semibold transition-colors",
        "disabled:cursor-not-allowed disabled:opacity-50 phx-submit-loading:opacity-60 cursor-pointer select-none",
        assigns.size == "md" && "h-9 px-4 text-sm",
        assigns.size == "sm" && "h-8 px-3 text-[13px]",
        case assigns.variant do
          "primary" -> "bg-action text-action-ink hover:brightness-110"
          "secondary" -> "bg-sunken text-ink hover:bg-line"
          "ghost" -> "text-ink hover:bg-sunken"
          "danger" -> "bg-sunken text-heart hover:bg-line"
        end,
        assigns.class
      ])

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@classes} {@rest}>{render_slot(@inner_block)}</.link>
      """
    else
      ~H"""
      <button class={@classes} {@rest}>{render_slot(@inner_block)}</button>
      """
    end
  end

  @doc """
  Renders an input with label and error messages. Accepts a
  `Phoenix.HTML.FormField` or explicit attributes. `type="select"`,
  `type="textarea"` and `type="checkbox"` are supported.
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :hint, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week hidden)

  attr :field, Phoenix.HTML.FormField
  attr :errors, :list, default: []
  attr :checked, :boolean
  attr :prompt, :string, default: nil
  attr :options, :list
  attr :multiple, :boolean, default: false
  attr :class, :any, default: nil
  attr :error_class, :any, default: nil

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "hidden"} = assigns) do
    ~H"""
    <input type="hidden" id={@id} name={@name} value={@value} {@rest} />
    """
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div class="mb-3">
      <label class="flex cursor-pointer items-start justify-between gap-4">
        <span>
          <span class="block text-sm font-medium">{@label}</span>
          <span :if={@hint} class="mt-0.5 block text-[13px] text-muted">{@hint}</span>
        </span>
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class={@class || "peer sr-only"}
          {@rest}
        />
        <span
          :if={is_nil(@class)}
          aria-hidden="true"
          class="relative mt-0.5 h-6 w-10 shrink-0 rounded-full bg-line transition-colors peer-checked:bg-action peer-focus-visible:ring-2 peer-focus-visible:ring-action after:absolute after:top-0.5 after:left-0.5 after:size-5 after:rounded-full after:bg-white after:shadow after:transition-transform peer-checked:after:translate-x-4"
        />
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="mb-3">
      <label :if={@label} for={@id} class="mb-1.5 block text-[13px] font-semibold text-muted">{@label}</label>
      <select
        id={@id}
        name={@name}
        class={[@class || field_class(), @errors != [] && (@error_class || "ring-heart")]}
        multiple={@multiple}
        {@rest}
      >
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <p :if={@hint} class="mt-1 text-[13px] text-muted">{@hint}</p>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="mb-3">
      <label :if={@label} for={@id} class="mb-1.5 block text-[13px] font-semibold text-muted">{@label}</label>
      <textarea
        id={@id}
        name={@name}
        class={[
          @class || [field_class(), "min-h-24 py-2.5"],
          @errors != [] && (@error_class || "ring-heart")
        ]}
        {@rest}
      >{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      <p :if={@hint} class="mt-1 text-[13px] text-muted">{@hint}</p>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div class="mb-3">
      <label :if={@label} for={@id} class="mb-1.5 block text-[13px] font-semibold text-muted">{@label}</label>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={[@class || field_class(), @errors != [] && (@error_class || "ring-heart")]}
        {@rest}
      />
      <p :if={@hint} class="mt-1 text-[13px] text-muted">{@hint}</p>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  defp field_class do
    "block w-full rounded-lg border-0 bg-sunken px-3 py-2 text-[15px] text-ink ring-1 ring-line " <>
      "placeholder:text-muted focus:ring-2 focus:ring-action focus:outline-none read-only:opacity-70"
  end

  defp error(assigns) do
    ~H"""
    <p class="mt-1.5 flex items-center gap-1.5 text-[13px] text-heart">
      <.icon name="hero-exclamation-circle-mini" class="size-4" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc "Renders a page header with title, subtitle and actions."
  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[@actions != [] && "flex items-center justify-between gap-6", "pb-4"]}>
      <div>
        <h1 class="text-xl font-bold tracking-tight">{render_slot(@inner_block)}</h1>
        <p :if={@subtitle != []} class="mt-1 text-sm text-muted">{render_slot(@subtitle)}</p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc "Renders a simple table."
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil
  attr :row_click, :any, default: nil
  attr :row_item, :any, default: &Function.identity/1

  slot :col, required: true do
    attr :label, :string
  end

  slot :action

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <table class="w-full text-left text-sm">
      <thead class="text-[13px] text-muted">
        <tr>
          <th :for={col <- @col} class="py-2 pr-4 font-semibold">{col[:label]}</th>
          <th :if={@action != []}><span class="sr-only">{gettext("Actions")}</span></th>
        </tr>
      </thead>
      <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
        <tr :for={row <- @rows} id={@row_id && @row_id.(row)} class="border-t border-line">
          <td
            :for={col <- @col}
            phx-click={@row_click && @row_click.(row)}
            class={["py-3 pr-4", @row_click && "hover:cursor-pointer"]}
          >
            {render_slot(col, @row_item.(row))}
          </td>
          <td :if={@action != []} class="w-0 py-3 font-semibold">
            <div class="flex gap-4">
              <%= for action <- @action do %>
                {render_slot(action, @row_item.(row))}
              <% end %>
            </div>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  @doc "Renders a data list."
  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <dl class="divide-y divide-line">
      <div :for={item <- @item} class="flex gap-4 py-3 text-sm">
        <dt class="w-1/3 shrink-0 font-semibold text-muted">{item.title}</dt>
        <dd class="min-w-0 flex-1">{render_slot(item)}</dd>
      </div>
    </dl>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com): `<.icon name="hero-x-mark" class="size-5" />`.
  """
  attr :name, :string, required: true
  attr :class, :any, default: "size-4"

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} aria-hidden="true" />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-out duration-200", "opacity-0 -translate-y-2",
         "opacity-100 translate-y-0"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 150,
      transition:
        {"transition-all ease-in duration-150", "opacity-100 translate-y-0",
         "opacity-0 -translate-y-2"}
    )
  end

  @doc "Translates an error message using gettext."
  def translate_error({msg, opts}) do
    if count = opts[:count] do
      Gettext.dngettext(ApertureWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(ApertureWeb.Gettext, "errors", msg, opts)
    end
  end

  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
