defmodule Aperture.PostsTest do
  use Aperture.DataCase, async: true

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Accounts, Notifications, Posts, Social}
  alias Aperture.Posts.Post

  setup do
    creator = user_fixture(username: "maya")
    fan = user_fixture(username: "fan")
    {:ok, _} = Social.follow(fan, creator)
    %{creator: creator, fan: fan}
  end

  describe "display dates" do
    test "a post without a date shows now", %{creator: creator} do
      post = post_fixture(creator)
      assert abs(DateTime.diff(post.display_at, DateTime.utc_now())) < 5
      refute Post.scheduled?(post)
      refute Post.backdated?(post)
    end

    test "a past date backdates the post into the timeline", %{creator: creator, fan: fan} do
      old = post_fixture(creator, display_at: "2019-05-01T18:40:00Z", caption: "old")
      new = post_fixture(creator, caption: "new")

      assert DateTime.compare(old.display_at, ~U[2019-05-01 18:40:00Z]) == :eq
      assert Post.backdated?(old)
      assert Enum.map(Posts.feed(fan), & &1.id) == [new.id, old.id]
      assert {:ok, _} = Posts.get_visible_post(fan, old.id)
    end

    test "a date-only value lands at noon UTC", %{creator: creator} do
      post = post_fixture(creator, display_at: "2020-02-29")
      assert DateTime.compare(post.display_at, ~U[2020-02-29 12:00:00Z]) == :eq
    end

    test "a local time with an offset is converted to UTC", %{creator: creator} do
      post = post_fixture(creator, display_at: "2024-06-01T09:00", timezone_offset_minutes: 300)
      assert DateTime.compare(post.display_at, ~U[2024-06-01 14:00:00Z]) == :eq
    end

    test "a future date schedules it: only the creator sees it", %{creator: creator, fan: fan} do
      post = post_fixture(creator, display_at: days_from_now(3))

      assert Post.scheduled?(post)
      assert Posts.feed(fan) == []
      assert {:error, :not_found} = Posts.get_visible_post(fan, post.id)
      assert Posts.list_profile_posts(fan, creator, :posts) == []

      assert {:ok, _} = Posts.get_visible_post(creator, post.id)
      assert [%{id: id}] = Posts.list_scheduled(creator)
      assert id == post.id
      assert Posts.count_scheduled(creator) == 1
      assert Posts.count_visible_posts(creator) == 0
    end

    test "rescheduling into the past publishes it", %{creator: creator, fan: fan} do
      post = post_fixture(creator, display_at: days_from_now(3))
      {:ok, post} = Posts.set_display_at(creator, post, "2021-01-01T00:00:00Z")
      refute Post.scheduled?(post)
      assert [%{id: id}] = Posts.feed(fan)
      assert id == post.id
    end

    test "mentions notify only once the post is visible", %{creator: creator, fan: fan} do
      post = post_fixture(creator, display_at: days_from_now(1), caption: "hello @fan")
      assert Notifications.list_notifications(fan) == []
      assert is_nil(post.notified_at)

      # Time passes: move it to just now, as the publisher would see it.
      Repo.update_all(Post, set: [display_at: DateTime.add(DateTime.utc_now(), -1, :second)])
      assert Posts.deliver_due_publications() >= 1

      assert [n] = Notifications.list_notifications(fan)
      assert n.type == "mention"
      # Running again doesn't notify twice.
      Posts.deliver_due_publications()
      assert length(Notifications.list_notifications(fan)) == 1
    end

    test "drafts and archived posts stay private", %{creator: creator, fan: fan} do
      draft = post_fixture(creator, status: "draft")
      live = post_fixture(creator)
      {:ok, _} = Posts.archive_post(creator, live)

      assert Posts.feed(fan) == []
      assert {:error, :not_found} = Posts.get_visible_post(fan, draft.id)
      assert [%{id: d}] = Posts.list_drafts(creator)
      assert d == draft.id
      assert [%{id: a}] = Posts.list_archived(creator)
      assert a == live.id
    end

    test "list_own_posts filters by status", %{creator: creator} do
      post_fixture(creator)
      post_fixture(creator, display_at: days_from_now(2))
      post_fixture(creator, status: "draft")

      assert length(Posts.list_own_posts(creator)) == 3
      assert length(Posts.list_own_posts(creator, status: "live")) == 1
      assert length(Posts.list_own_posts(creator, status: "scheduled")) == 1
      assert length(Posts.list_own_posts(creator, status: "draft")) == 1
    end
  end

  describe "kinds and media" do
    test "several images make a carousel", %{creator: creator} do
      post = post_fixture(creator, media_count: 3)
      assert post.kind == "carousel"
      assert length(post.media) == 3
    end

    test "media can't be reused or borrowed", %{creator: creator, fan: fan} do
      asset = media_fixture(creator)
      assert {:error, _} = Posts.create_post(fan, %{"media_ids" => [asset.id]})
      assert {:ok, _} = Posts.create_post(creator, %{"media_ids" => [asset.id]})
      assert {:error, _} = Posts.create_post(creator, %{"media_ids" => [asset.id]})
    end

    test "a post needs media", %{creator: creator} do
      assert {:error, _} = Posts.create_post(creator, %{"caption" => "nothing"})
    end
  end

  describe "privacy and blocking" do
    test "private accounts hide posts from non-followers", %{creator: creator} do
      {:ok, creator} = Accounts.update_user_profile(creator, %{"is_private" => true})
      post = post_fixture(creator)
      stranger = user_fixture()

      assert {:error, _} = Posts.get_visible_post(stranger, post.id)
      assert {:error, _} = Posts.get_visible_post(nil, post.id)
      refute Enum.any?(Posts.explore(stranger), &(&1.id == post.id))
    end

    test "blocking hides posts both ways", %{creator: creator, fan: fan} do
      post = post_fixture(creator)
      {:ok, _} = Social.block(creator, fan)
      assert {:error, _} = Posts.get_visible_post(fan, post.id)
      assert Posts.feed(fan) == []
    end
  end

  describe "interactions" do
    test "likes and comments keep counts and notify", %{creator: creator, fan: fan} do
      post = post_fixture(creator)
      {:ok, _} = Posts.like_post(fan, post)
      {:ok, _} = Posts.like_post(fan, post)
      {:ok, comment} = Posts.add_comment(fan, post, %{"body" => "Lovely #light"})

      {:ok, reply} =
        Posts.add_comment(creator, post, %{"body" => "thanks", "parent_id" => comment.id})

      {:ok, post} = Posts.get_visible_post(fan, post.id)
      assert post.likes_count == 1
      assert post.comments_count == 2
      assert post.liked_by_viewer

      assert [top] = Posts.list_comments(post, fan)
      assert [%{id: rid}] = top.replies
      assert rid == reply.id

      types =
        creator
        |> Notifications.list_notifications()
        |> Enum.map(& &1.type)
        |> Enum.reject(&(&1 == "follow"))
        |> Enum.sort()

      assert types == ["comment", "like"]

      {:ok, _} = Posts.unlike_post(fan, post)
      {:ok, post} = Posts.get_visible_post(fan, post.id)
      assert post.likes_count == 0
    end

    test "comments can be turned off", %{creator: creator, fan: fan} do
      post = post_fixture(creator, comments_disabled: true)
      assert {:error, _} = Posts.add_comment(fan, post, %{"body" => "hi"})
    end

    test "hashtags are indexed from captions", %{creator: creator, fan: fan} do
      post_fixture(creator, caption: "Dusk at the harbor #Film #lagos")
      assert [%{}] = Posts.hashtag_posts(fan, "film")
      assert Posts.count_hashtag_posts(fan, "lagos") == 1
      assert [%{name: "film"}] = Posts.search_hashtags("fil")
    end

    test "at most three posts can be pinned", %{creator: creator} do
      posts = for _ <- 1..4, do: post_fixture(creator)
      for p <- Enum.take(posts, 3), do: assert({:ok, _} = Posts.pin_post(creator, p))
      assert {:error, _} = Posts.pin_post(creator, List.last(posts))
    end

    test "saving into a collection", %{creator: creator, fan: fan} do
      post = post_fixture(creator)
      {:ok, c} = Posts.create_collection(fan, %{"name" => "Inspiration"})
      {:ok, _} = Posts.save_post(fan, post, c.id)
      assert [%{id: id}] = Posts.list_saved(fan, collection_id: c.id)
      assert id == post.id
    end
  end
end
