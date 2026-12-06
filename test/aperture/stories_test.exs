defmodule Aperture.StoriesTest do
  use Aperture.DataCase, async: true

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Messaging, Social, Stories}

  setup do
    owner = user_fixture()
    viewer = user_fixture()
    {:ok, _} = Social.follow(viewer, owner)
    %{owner: owner, viewer: viewer}
  end

  test "stories last a day from their display date", %{owner: owner, viewer: viewer} do
    story_fixture(owner)
    story_fixture(owner, display_at: days_from_now(-3))
    story_fixture(owner, display_at: days_from_now(2))

    assert [_] = Stories.list_active_stories(viewer, owner)
    assert [%{user: %{id: id}, unseen: 1}] = Stories.tray(viewer)
    assert id == owner.id
    assert length(Stories.list_archive(owner)) == 3
    assert [_] = Stories.list_scheduled_stories(owner)
  end

  test "deleting a story removes it, its media and the files", %{owner: owner, viewer: viewer} do
    story = story_fixture(owner) |> Aperture.Repo.preload(:media)
    file = Path.join(Aperture.Media.root(), story.media.path)
    assert File.exists?(file)

    assert {:ok, _} = Stories.delete_story(owner, story)
    refute Aperture.Repo.get(Aperture.Stories.Story, story.id)
    refute Aperture.Repo.get(Aperture.Media.Asset, story.media.id)
    refute File.exists?(file)
    assert {:error, :forbidden} = Stories.delete_story(viewer, story)
  end

  test "viewing marks stories seen", %{owner: owner, viewer: viewer} do
    story = story_fixture(owner)
    Stories.mark_viewed(viewer, story)
    assert Stories.all_seen?(viewer, owner)
    assert [%{viewer: %{id: id}}] = Stories.list_viewers(owner, story)
    assert id == viewer.id
  end

  test "close friends stories are limited to the list", %{owner: owner, viewer: viewer} do
    story_fixture(owner, audience: "close_friends")
    assert Stories.list_active_stories(viewer, owner) == []

    Social.add_close_friend(owner, viewer)
    assert [_] = Stories.list_active_stories(viewer, owner)
  end

  test "replies arrive as direct messages", %{owner: owner, viewer: viewer} do
    story = story_fixture(owner)
    {:ok, _} = Stories.reply(viewer, story, "Love this")

    assert [%{last_message: %{body: "Love this", story_id: sid}}] =
             Messaging.list_conversations(owner)

    assert sid == story.id
  end

  test "highlights keep expired stories on the profile", %{owner: owner, viewer: viewer} do
    old = story_fixture(owner, display_at: days_from_now(-30))
    {:ok, h} = Stories.create_highlight(owner, %{"title" => "Summer", "story_ids" => [old.id]})
    assert {:ok, %{items: [_]}} = Stories.get_visible_highlight(viewer, h.id)
    assert [%{title: "Summer"}] = Stories.list_highlights(viewer, owner)
  end
end
