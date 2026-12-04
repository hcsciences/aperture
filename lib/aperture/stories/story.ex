defmodule Aperture.Stories.Story do
  use Ecto.Schema
  import Ecto.Changeset

  @lifetime_hours 24
  @audiences ~w(everyone close_friends)

  schema "stories" do
    field :caption, :string
    field :link_url, :string
    field :audience, :string, default: "everyone"
    field :display_at, :utc_datetime_usec
    field :expires_at, :utc_datetime_usec
    field :views_count, :integer, default: 0
    field :viewed_by_viewer, :boolean, virtual: true, default: false
    belongs_to :user, Aperture.Accounts.User
    has_one :media, Aperture.Media.Asset
    timestamps(type: :utc_datetime_usec)
  end

  def audiences, do: @audiences
  def lifetime_hours, do: @lifetime_hours

  def changeset(story, attrs) do
    story
    |> cast(attrs, [:caption, :link_url, :audience, :display_at])
    |> then(fn cs ->
      if get_field(cs, :display_at), do: cs, else: put_change(cs, :display_at, DateTime.utc_now())
    end)
    |> validate_required([:audience, :display_at])
    |> validate_inclusion(:audience, @audiences)
    |> validate_length(:caption, max: 500)
    |> validate_format(:link_url, ~r{^https?://[^\s]+$}, message: "must be a valid http(s) URL")
    |> then(fn cs ->
      put_change(
        cs,
        :expires_at,
        DateTime.add(get_field(cs, :display_at), @lifetime_hours, :hour)
      )
    end)
  end

  def active?(%__MODULE__{display_at: d, expires_at: e}, now \\ DateTime.utc_now()) do
    DateTime.compare(d, now) != :gt and DateTime.compare(e, now) == :gt
  end
end
