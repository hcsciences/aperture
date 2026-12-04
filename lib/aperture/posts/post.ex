defmodule Aperture.Posts.Post do
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(photo carousel reel)
  @statuses ~w(published draft archived)

  schema "posts" do
    field :kind, :string
    field :caption, :string
    field :location, :string
    field :audio_name, :string
    field :status, :string, default: "published"
    field :display_at, :utc_datetime_usec
    field :comments_disabled, :boolean, default: false
    field :hide_like_count, :boolean, default: false
    field :pinned_at, :utc_datetime_usec
    field :edited_at, :utc_datetime_usec
    field :notified_at, :utc_datetime_usec
    field :likes_count, :integer, default: 0
    field :comments_count, :integer, default: 0
    field :saves_count, :integer, default: 0
    field :views_count, :integer, default: 0

    # Per-viewer virtual fields, filled in by Aperture.Posts.put_viewer_state/2
    field :liked_by_viewer, :boolean, virtual: true, default: false
    field :saved_by_viewer, :boolean, virtual: true, default: false

    belongs_to :user, Aperture.Accounts.User
    has_many :media, Aperture.Media.Asset, preload_order: [asc: :position]
    has_many :tags, Aperture.Posts.PostTag
    has_many :comments, Aperture.Posts.Comment
    many_to_many :hashtags, Aperture.Posts.Hashtag, join_through: "post_hashtags"

    timestamps(type: :utc_datetime_usec)
  end

  def kinds, do: @kinds
  def statuses, do: @statuses

  def create_changeset(post, attrs) do
    post
    |> cast(attrs, [
      :kind,
      :caption,
      :location,
      :audio_name,
      :status,
      :display_at,
      :comments_disabled,
      :hide_like_count
    ])
    |> put_default_display_at()
    |> common_validations()
  end

  def update_changeset(post, attrs) do
    post
    |> cast(attrs, [
      :caption,
      :location,
      :audio_name,
      :status,
      :display_at,
      :comments_disabled,
      :hide_like_count
    ])
    |> common_validations()
    |> then(fn cs ->
      if cs.changes != %{}, do: put_change(cs, :edited_at, DateTime.utc_now()), else: cs
    end)
  end

  defp put_default_display_at(changeset) do
    if get_field(changeset, :display_at),
      do: changeset,
      else: put_change(changeset, :display_at, DateTime.utc_now())
  end

  defp common_validations(changeset) do
    changeset
    |> validate_required([:kind, :status, :display_at])
    |> validate_inclusion(:kind, @kinds)
    |> validate_inclusion(:status, @statuses)
    |> validate_length(:caption, max: 2200)
    |> validate_length(:location, max: 120)
    |> validate_length(:audio_name, max: 120)
    |> validate_change(:display_at, fn :display_at, dt ->
      if dt.year < 1900 or dt.year > 2200,
        do: [display_at: "must be between the years 1900 and 2200"],
        else: []
    end)
  end

  @doc "True when the creator chose a date in the future that has not arrived yet."
  def scheduled?(%__MODULE__{status: "published", display_at: at}),
    do: DateTime.compare(at, DateTime.utc_now()) == :gt

  def scheduled?(_), do: false

  @doc "True when the post shows as an earlier date than it was actually created."
  def backdated?(%__MODULE__{display_at: at, inserted_at: ins}) when not is_nil(ins),
    do: DateTime.diff(ins, at, :second) > 60

  def backdated?(_), do: false
end
