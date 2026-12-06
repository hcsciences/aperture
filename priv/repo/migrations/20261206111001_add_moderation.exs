defmodule Aperture.Repo.Migrations.AddModeration do
  use Ecto.Migration

  def change do
    # A suspended account can't sign in and is hidden from everyone else.
    alter table(:users) do
      add :suspended_at, :utc_datetime
    end

    # Someone flagging a post, comment, story, message or account for the
    # server's admins. `subject_user_id` is the account responsible for it;
    # `excerpt` keeps what it said when it was reported, so an edit can't hide it.
    create table(:reports) do
      add :reporter_id, references(:users, on_delete: :nilify_all)
      add :subject_user_id, references(:users, on_delete: :delete_all), null: false
      add :subject_type, :string, null: false
      add :subject_id, :integer, null: false
      add :reason, :string, null: false
      add :details, :text
      add :excerpt, :text
      add :status, :string, null: false, default: "open"
      add :resolution, :string
      add :resolved_by_id, references(:users, on_delete: :nilify_all)
      add :resolved_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:reports, [:status, :inserted_at])
    create index(:reports, [:subject_type, :subject_id])
    create index(:reports, [:subject_user_id])

    create unique_index(:reports, [:reporter_id, :subject_type, :subject_id],
             where: "status = 'open'",
             name: :reports_one_open_per_reporter
           )
  end
end
