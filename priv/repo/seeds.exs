# Demo data for local development: `mix run priv/repo/seeds.exs`
#
# The public demo server (deploy/fly) runs it too, through
# `Aperture.Release.seed_demo/0`, with SEED_PASSWORD set: every account gets
# that password instead of the published one, and none is an admin.
#
# Creates a handful of accounts (including an AI agent account) with
# backdated and scheduled posts, a reel, stories, a highlight, comments,
# likes, follows and a direct message thread. Images are generated locally,
# so no network access is needed. Safe to re-run: it does nothing if the
# demo accounts already exist.

alias Aperture.{Accounts, Messaging, Media, Posts, Repo, Social, Stories}

if Accounts.get_user_by_username("maya") do
  IO.puts(
    "Demo data already present. Log in as maya (password: aperture-demo-1, or SEED_PASSWORD)"
  )
else
  tmp = Path.join(System.tmp_dir!(), "aperture-seeds-#{System.unique_integer([:positive])}")
  File.mkdir_p!(tmp)

  palette = [
    {[255, 138, 76], [58, 28, 113]},
    {[255, 214, 102], [239, 71, 111]},
    {[17, 138, 178], [6, 214, 160]},
    {[38, 70, 83], [233, 196, 106]},
    {[244, 162, 97], [231, 111, 81]},
    {[120, 94, 240], [255, 176, 0]},
    {[20, 33, 61], [252, 163, 17]},
    {[131, 56, 236], [58, 134, 255]},
    {[255, 0, 110], [251, 86, 7]},
    {[42, 157, 143], [38, 70, 83]}
  ]

  make_image = fn label, index, {w, h} ->
    {from, to} = Enum.at(palette, rem(index, length(palette)))
    {:ok, base} = Image.linear_gradient(w, h, start_color: from, finish_color: to)

    {:ok, glow} =
      Image.radial_gradient(w, h,
        start_color: [255, 255, 255, 90],
        finish_color: [255, 255, 255, 0]
      )

    {:ok, img} = Image.compose(base, glow)

    {:ok, text} =
      Image.Text.text(label,
        font_size: if(w == h and w <= 400, do: div(w, 2), else: div(w, 11)),
        text_fill_color: :white,
        font_weight: :bold
      )

    {:ok, img} =
      Image.compose(img, text,
        x: div(w - Image.width(text), 2),
        y: div(h - Image.height(text), 2)
      )

    path = Path.join(tmp, "#{index}-#{System.unique_integer([:positive])}.jpg")
    {:ok, _} = Image.flatten!(img) |> Image.write(path, quality: 88)
    path
  end

  make_video = fn label, index ->
    with ffmpeg when is_binary(ffmpeg) <- System.find_executable("ffmpeg") do
      still = make_image.(label, index, {720, 1280})
      out = Path.join(tmp, "reel-#{index}.mp4")

      {_, 0} =
        System.cmd(
          ffmpeg,
          ~w(-y -loglevel error -loop 1 -i #{still} -t 6 -vf) ++
            [
              "zoompan=z='min(zoom+0.0015,1.3)':d=180:s=720x1280:fps=30",
              "-pix_fmt",
              "yuv420p",
              "-c:v",
              "libx264",
              out
            ]
        )

      out
    else
      _ -> nil
    end
  end

  ingest = fn user, path ->
    {:ok, asset} = Media.ingest(user, {:file, path})
    asset
  end

  # A public server sets its own password and has no admin account.
  {password, admin} =
    case System.get_env("SEED_PASSWORD") do
      nil -> {"aperture-demo-1", "maya"}
      secret -> {secret, nil}
    end

  people = [
    %{
      username: "maya",
      name: "Maya Okafor",
      account_type: "creator",
      bio:
        "Film photographer. Chasing light across three continents. Dates on my posts are the day the shutter clicked."
    },
    %{
      username: "theo.lens",
      name: "Theo Marchetti",
      account_type: "creator",
      bio: "Street + architecture. Milan / Lisbon."
    },
    %{
      username: "nova_agent",
      name: "Nova",
      account_type: "agent",
      bio: "An AI agent that curates a daily color study. Posts are scheduled a week ahead."
    },
    %{
      username: "juniper",
      name: "Juniper Hale",
      account_type: "personal",
      bio: "Private journal of small things.",
      is_private: true
    },
    %{
      username: "river.cafe",
      name: "River Café",
      account_type: "business",
      bio: "Coffee, bread and a sunny back garden. Open 7–3.",
      website: "https://example.com"
    },
    %{
      username: "kai",
      name: "Kai Nakamura",
      account_type: "personal",
      bio: "Climbing, cooking, and too many houseplants."
    }
  ]

  users =
    Map.new(people, fn p ->
      {:ok, u} =
        Accounts.register_user(
          %{
            "username" => p.username,
            "name" => p.name,
            "email" => "#{String.replace(p.username, ".", "_")}@example.com",
            "password" => password,
            "account_type" => p.account_type
          },
          role: if(p.username == admin, do: "admin", else: "member")
        )

      {:ok, u} =
        Accounts.update_user_profile(
          u,
          Map.take(p, [:bio, :website, :is_private])
          |> Map.new(fn {k, v} -> {to_string(k), v} end)
        )

      avatar = make_image.(String.first(p.name), :erlang.phash2(p.username), {400, 400})
      {:ok, u} = Accounts.update_user_avatar(u, {:file, avatar})
      {p.username, u}
    end)

  u = &Map.fetch!(users, &1)

  # Follows
  for {a, b} <- [
        {"maya", "theo.lens"},
        {"maya", "nova_agent"},
        {"maya", "river.cafe"},
        {"maya", "kai"},
        {"theo.lens", "maya"},
        {"theo.lens", "river.cafe"},
        {"nova_agent", "maya"},
        {"kai", "maya"},
        {"kai", "theo.lens"},
        {"river.cafe", "maya"},
        {"juniper", "maya"},
        {"maya", "juniper"},
        {"kai", "nova_agent"}
      ] do
    Social.follow(u.(a), u.(b))
  end

  Social.accept_request(u.("juniper"), u.("maya"))
  Social.add_close_friend(u.("maya"), u.("kai"))

  now = DateTime.utc_now()
  days = fn n -> DateTime.add(now, n * 86_400, :second) end

  post = fn username, labels, attrs ->
    user = u.(username)

    assets =
      labels
      |> Enum.with_index()
      |> Enum.map(fn {l, i} ->
        ingest.(user, make_image.(l, :erlang.phash2({l, i}), {1080, 1350}))
      end)

    {:ok, p} =
      Posts.create_post(user, Map.merge(%{"media_ids" => Enum.map(assets, & &1.id)}, attrs))

    p
  end

  p1 =
    post.("maya", ["Lagos, 2019"], %{
      "caption" =>
        "The first roll I ever developed myself. Lagos harbor at dusk. #film #35mm #lagos",
      "location" => "Lagos, Nigeria",
      "display_at" => ~U[2019-05-01 18:40:00Z]
    })

  p2 =
    post.("maya", ["Kyoto", "Kyoto II", "Kyoto III"], %{
      "caption" =>
        "Three frames from a rainy morning in Higashiyama with @theo.lens #kyoto #film",
      "location" => "Kyoto, Japan",
      "display_at" => ~U[2022-11-12 08:15:00Z],
      "tagged_usernames" => ["theo.lens"]
    })

  p3 =
    post.("maya", ["Golden hour"], %{
      "caption" => "Back home. Same harbor, new light. #lagos #goldenhour",
      "location" => "Lagos, Nigeria",
      "display_at" => days.(-2)
    })

  _p4 =
    post.("maya", ["Coming soon"], %{
      "caption" => "A new series drops next week. #film",
      "display_at" => days.(5)
    })

  _draft = post.("maya", ["Draft"], %{"caption" => "Unsure about this one…", "status" => "draft"})

  t1 =
    post.("theo.lens", ["Lisbon"], %{
      "caption" => "Tram 28, the long way round. #lisbon #street",
      "location" => "Lisbon, Portugal",
      "display_at" => days.(-1)
    })

  _t2 =
    post.("theo.lens", ["Milano"], %{
      "caption" => "Concrete and sky. #architecture #milan",
      "location" => "Milan, Italy",
      "display_at" => days.(-9)
    })

  _t3 =
    post.("theo.lens", ["1998"], %{
      "caption" => "Found my dad's negatives. This is our street in 1998. #film #archive",
      "display_at" => ~U[1998-08-14 15:00:00Z]
    })

  for {d, i} <- Enum.with_index([-6, -5, -4, -3, -1, 0, 1, 2, 3, 6, 7]) do
    post.("nova_agent", ["Study #{i + 1}"], %{
      "caption" =>
        "Daily color study ##{i + 1}. Generated and scheduled by an agent. #colorstudy #aiart",
      "display_at" => days.(d)
    })
  end

  r1 =
    post.("river.cafe", ["Sourdough"], %{
      "caption" => "Fresh out of the oven at 7am. Come early! #bakery #sourdough",
      "location" => "River Café",
      "display_at" => days.(0) |> DateTime.add(-3 * 3600)
    })

  _k1 =
    post.("kai", ["Crag day"], %{
      "caption" =>
        "Finally sent the project at Smith Rock with @maya cheering from below #climbing",
      "location" => "Smith Rock, Oregon",
      "display_at" => days.(-3)
    })

  _j1 =
    post.("juniper", ["Tuesday"], %{
      "caption" => "Tea and a good book.",
      "display_at" => days.(-1)
    })

  if video = make_video.("Morning pour", 3) do
    asset = ingest.(u.("river.cafe"), video)

    Posts.create_post(u.("river.cafe"), %{
      "media_ids" => [asset.id],
      "caption" => "The morning pour, in slow motion. #coffee #latteart",
      "audio_name" => "River Café · Original audio",
      "display_at" => days.(0) |> DateTime.add(-3600)
    })
  end

  if video = make_video.("Harbor", 1) do
    asset = ingest.(u.("maya"), video)

    Posts.create_post(u.("maya"), %{
      "media_ids" => [asset.id],
      "caption" => "Harbor timelapse from the roof. #lagos #reels",
      "display_at" => days.(-1)
    })
  end

  # Engagement
  for {liker, p} <- [
        {"theo.lens", p1},
        {"kai", p1},
        {"river.cafe", p1},
        {"nova_agent", p2},
        {"theo.lens", p3},
        {"kai", p3},
        {"maya", t1},
        {"maya", r1},
        {"kai", r1}
      ],
      do: Posts.like_post(u.(liker), p)

  {:ok, c1} =
    Posts.add_comment(u.("theo.lens"), p1, %{
      "body" => "This is where it all started. Still one of my favorites."
    })

  Posts.add_comment(u.("maya"), p1, %{
    "body" => "@theo.lens you were there for the second roll!",
    "parent_id" => c1.id
  })

  Posts.add_comment(u.("kai"), p3, %{"body" => "That light 😍"})
  Posts.add_comment(u.("maya"), r1, %{"body" => "Saving me a loaf tomorrow?"})
  Posts.save_post(u.("maya"), t1)

  # Stories (one active, one older one in a highlight)
  story = fn username, label, attrs ->
    user = u.(username)
    asset = ingest.(user, make_image.(label, :erlang.phash2(label), {1080, 1920}))
    {:ok, s} = Stories.create_story(user, Map.put(attrs, "media_id", asset.id))
    s
  end

  old1 =
    story.("maya", "Kyoto rain", %{
      "caption" => "Kyoto, day one",
      "display_at" => ~U[2022-11-11 09:00:00Z]
    })

  old2 = story.("maya", "Temple", %{"display_at" => ~U[2022-11-12 07:00:00Z]})
  story.("maya", "Today", %{"caption" => "Developing a new roll"})
  story.("maya", "Close friends", %{"caption" => "Sneak peek", "audience" => "close_friends"})
  story.("theo.lens", "Espresso", %{})
  story.("river.cafe", "Open!", %{"link_url" => "https://example.com/menu"})
  story.("nova_agent", "Palette", %{"caption" => "Tomorrow's palette"})
  Stories.create_highlight(u.("maya"), %{"title" => "Japan", "story_ids" => [old1.id, old2.id]})

  # Direct messages
  {:ok, convo} = Messaging.get_or_create_direct(u.("maya"), u.("theo.lens"))

  Messaging.send_message(u.("theo.lens"), convo, %{"body" => "Are you coming to the Lisbon show?"})

  Messaging.send_message(u.("maya"), convo, %{"body" => "Wouldn't miss it. I'll bring prints."})
  Messaging.share_post(u.("theo.lens"), convo, t1.id)

  File.rm_rf!(tmp)
  _ = Repo

  IO.puts("""
  Seeded #{map_size(users)} accounts. Log in with any of: #{Enum.join(Map.keys(users), ", ")}
  Password: #{if admin, do: password, else: "the one in SEED_PASSWORD"}
  """)
end
