defmodule Aperture.Moderation.Report do
  @moduledoc "Someone flagging content or an account for the server's admins."
  use Ecto.Schema
  import Ecto.Changeset

  @subject_types ~w(post comment story message user)
  @reasons ~w(spam nudity harassment hate violence self_harm scam false_information intellectual_property other)
  @resolutions ~w(dismissed removed suspended)

  schema "reports" do
    field :subject_type, :string
    field :subject_id, :integer
    field :reason, :string
    field :details, :string
    field :excerpt, :string
    field :status, :string, default: "open"
    field :resolution, :string
    field :resolved_at, :utc_datetime
    belongs_to :reporter, Aperture.Accounts.User
    belongs_to :subject_user, Aperture.Accounts.User
    belongs_to :resolved_by, Aperture.Accounts.User
    timestamps(type: :utc_datetime)
  end

  def subject_types, do: @subject_types
  def reasons, do: @reasons
  def resolutions, do: @resolutions

  @doc "What each reason reads as, for people choosing one and admins reviewing."
  def reason_label("spam"), do: "Spam"
  def reason_label("nudity"), do: "Nudity or sexual content"
  def reason_label("harassment"), do: "Bullying or harassment"
  def reason_label("hate"), do: "Hate speech or symbols"
  def reason_label("violence"), do: "Violence or threats"
  def reason_label("self_harm"), do: "Suicide or self-harm"
  def reason_label("scam"), do: "Scam or fraud"
  def reason_label("false_information"), do: "False information"
  def reason_label("intellectual_property"), do: "Uses my work without permission"
  def reason_label(_), do: "Something else"

  def changeset(report, attrs) do
    report
    |> cast(attrs, [:subject_type, :subject_id, :reason, :details])
    |> validate_required([:subject_type, :subject_id, :reason])
    |> validate_inclusion(:subject_type, @subject_types)
    |> validate_inclusion(:reason, @reasons)
    |> update_change(:details, &(&1 && String.trim(&1)))
    |> validate_length(:details, max: 1000)
  end
end
