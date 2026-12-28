# frozen_string_literal: true

RSpec.describe "Shadowban" do
  fab!(:author) { Fabricate(:user, username: "RegularJoe", refresh_auto_groups: true) }
  fab!(:banned) { Fabricate(:user, username: "BadGuy", refresh_auto_groups: true) }
  fab!(:viewer) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:moderator)
  fab!(:topic) { Fabricate(:topic, user: author, title: "An ordinary topic about gardening") }
  fab!(:op) { Fabricate(:post, topic: topic, user: author, raw: "The opening post of this topic") }
  fab!(:visible_reply) do
    Fabricate(:post, topic: topic, user: viewer, raw: "A perfectly visible reply here")
  end
  fab!(:hidden_reply) do
    Fabricate(
      :post,
      topic: topic,
      user: banned,
      raw: "zanzibar secret reply content",
      reply_to_post_number: 1,
    )
  end
  fab!(:banned_topic) do
    Fabricate(:topic, user: banned, title: "Zanzibar topic by the banned user")
  end
  fab!(:banned_op) do
    Fabricate(:post, topic: banned_topic, user: banned, raw: "zanzibar secret opening post")
  end

  fab!(:ban) do
    DiscourseShadowban::Ban.create!(
      user: banned,
      created_by: moderator,
      reason: "Being rude",
      ends_at: 7.days.from_now,
    )
  end

  before do
    SiteSetting.shadowban_enabled = true
    SiteSetting.shadowban_show_to_staff = false
    [hidden_reply, banned_op].each { |post| DiscourseShadowban::MarkedPost.mark!(post) }
    Topic.reset_highest(topic.id)
  end

  def stream_ids(path = "/t/#{topic.slug}/#{topic.id}.json")
    get path
    expect(response.status).to eq(200)
    response.parsed_body["post_stream"]["posts"].map { |p| p["id"] }
  end

  def latest_ids
    get "/latest.json"
    expect(response.status).to eq(200)
    response.parsed_body["topic_list"]["topics"].map { |t| t["id"] }
  end

  describe "settings" do
    it "does nothing while the plugin is disabled" do
      SiteSetting.shadowban_enabled = false
      sign_in(viewer)
      expect(stream_ids).to include(hidden_reply.id)
      expect(latest_ids).to include(banned_topic.id)
    end

    it "does not mark posts while the plugin is disabled" do
      SiteSetting.shadowban_enabled = false
      post = PostCreator.create!(banned, topic_id: topic.id, raw: "Written while it was disabled")
      SiteSetting.shadowban_enabled = true
      sign_in(viewer)
      expect(stream_ids).to include(post.id)
    end
  end

  describe "what is marked" do
    def write(raw = "This is one more reply")
      PostCreator.create!(banned, topic_id: topic.id, raw: raw)
    end

    before { sign_in(viewer) }

    it "only marks posts written during the shadowban" do
      ban.update!(lifted_at: Time.zone.now)
      before = write("Written before the shadowban")
      ban.update!(lifted_at: nil)
      during = write("Written during the shadowban")
      freeze_time(8.days.from_now)
      after = write("Written after it has ended")

      ids = stream_ids
      expect(ids).to include(before.id, after.id)
      expect(ids).not_to include(during.id)
      expect(DiscourseShadowban::MarkedPost.pluck(:post_id)).to contain_exactly(
        hidden_reply.id,
        banned_op.id,
        during.id,
      )
    end

    it "keeps topics from before the shadowban, but hides new replies in them" do
      ban.update!(lifted_at: Time.zone.now)
      old_topic = Fabricate(:topic, user: banned)
      old_op = Fabricate(:post, topic: old_topic, user: banned)
      ban.update!(lifted_at: nil)
      reply =
        PostCreator.create!(banned, topic_id: old_topic.id, raw: "Written during the shadowban")
      expect(latest_ids).to include(old_topic.id)
      expect(stream_ids("/t/#{old_topic.id}.json")).to eq([old_op.id])
      expect(old_topic.reload.posts_count).to eq(1)
      expect(DiscourseShadowban).to be_marked(reply)
    end

    it "hides a whole topic started during the shadowban" do
      post =
        PostCreator.create!(banned, title: "A brand new topic to look at", raw: "Some text here")
      expect(latest_ids).not_to include(post.topic_id)
      sign_in(banned)
      expect(latest_ids).to include(post.topic_id)
    end

    it "does not mark posts by others" do
      post = PostCreator.create!(author, topic_id: topic.id, raw: "Somebody else writes this")
      expect(DiscourseShadowban).not_to be_marked(post)
    end

    it "forgets the shadowbans of deleted users" do
      Post.where(user: banned).destroy_all
      Topic.where(user: banned).destroy_all
      UserDestroyer.new(Discourse.system_user).destroy(banned)
      expect(DiscourseShadowban::Ban.exists?(user_id: banned.id)).to eq(false)
    end
  end

  describe "who can see the posts" do
    it "hides them from anonymous users" do
      expect(stream_ids).to contain_exactly(op.id, visible_reply.id)
      expect(latest_ids).to contain_exactly(topic.id)
    end

    it "hides them from other users" do
      sign_in(viewer)
      expect(stream_ids).to contain_exactly(op.id, visible_reply.id)
      expect(latest_ids).to contain_exactly(topic.id)
    end

    it "shows them to their author" do
      sign_in(banned)
      expect(stream_ids).to include(hidden_reply.id)
      expect(latest_ids).to include(banned_topic.id)
      get "/t/#{banned_topic.id}.json"
      expect(response.status).to eq(200)
      get "/posts/#{hidden_reply.id}.json"
      expect(response.status).to eq(200)
    end

    it "follows the staff setting" do
      sign_in(moderator)
      expect(stream_ids).not_to include(hidden_reply.id)
      SiteSetting.shadowban_show_to_staff = true
      expect(stream_ids).to include(hidden_reply.id)
      expect(latest_ids).to include(banned_topic.id)
    end
  end

  describe "other ways to reach the posts" do
    before { sign_in(viewer) }

    it "hides posts requested by id through the topic" do
      get "/t/#{topic.id}/posts.json", params: { post_ids: [hidden_reply.id, op.id] }
      expect(response.parsed_body["post_stream"]["posts"].map { |p| p["id"] }).to eq([op.id])
    end

    it "hides replies to a post" do
      PostReply.find_or_create_by!(post_id: op.id, reply_post_id: hidden_reply.id)
      get "/posts/#{op.id}/replies.json"
      expect(response.status).to eq(200)
      expect(response.body).not_to include("zanzibar")
    end

    it "hides posts in the nested view" do
      SiteSetting.nested_replies_enabled = true
      child =
        PostCreator.create!(
          banned,
          topic_id: topic.id,
          raw: "zanzibar nested child",
          reply_to_post_number: visible_reply.post_number,
        )
      %w[top new old].each do |sort|
        get "/n/#{topic.slug}/#{topic.id}.json", params: { sort: sort }
        expect(response.status).to eq(200)
        expect(response.body).to include("perfectly visible")
        expect(response.body).not_to include("zanzibar")
      end
      get "/n/#{topic.slug}/#{topic.id}.json", params: { sort: "top" }
      node = response.parsed_body["roots"].find { |r| r["id"] == visible_reply.id }
      expect(node["direct_reply_count"]).to eq(0)
      get "/n/#{topic.slug}/#{topic.id}/children/#{visible_reply.post_number}.json",
          params: {
            sort: "top",
          }
      expect(response.body).not_to include("zanzibar")
    end

    it "hides posts in search" do
      SearchIndexer.enable
      [hidden_reply, banned_op, visible_reply].each { |p| SearchIndexer.index(p, force: true) }
      get "/search.json", params: { q: "perfectly" }
      expect(response.body).to include("perfectly")
      get "/search.json", params: { q: "zanzibar" }
      expect(response.parsed_body["posts"]).to be_blank
    ensure
      SearchIndexer.disable
    end

    it "hides topics from the similar topics suggestions" do
      SearchIndexer.enable
      SiteSetting.minimum_topics_similar = 0
      [topic, banned_topic].each { |t| SearchIndexer.index(t, force: true) }
      [op, banned_op].each { |p| SearchIndexer.index(p, force: true) }
      expect(Topic.similar_to("ordinary topic gardening", "opening post", viewer)).to include(topic)
      title = "Zanzibar topic by the banned user"
      expect(Topic.similar_to(title, "zanzibar secret", viewer)).not_to include(banned_topic)
      expect(Topic.similar_to(title, "zanzibar secret", banned)).to include(banned_topic)
    ensure
      SearchIndexer.disable
    end

    it "hides posts in the nested view with hot sort and flattened replies" do
      SiteSetting.nested_replies_enabled = true
      SiteSetting.nested_replies_hot_sort_enabled = true
      SiteSetting.nested_replies_cap_nesting_depth = true
      SiteSetting.nested_replies_max_depth = 1
      parent = Fabricate(:post, topic: topic, user: author, reply_to_post_number: 2)
      [viewer, banned].each do |user|
        Fabricate(
          :post,
          topic: topic,
          user: user,
          raw: user == banned ? "zanzibar deep child" : "a visible deep child",
          reply_to_post_number: parent.post_number,
        )
      end
      %w[hot top].each do |sort|
        get "/n/#{topic.slug}/#{topic.id}.json", params: { sort: sort }
        expect(response.status).to eq(200)
        expect(response.body).not_to include("zanzibar")
        get "/n/#{topic.slug}/#{topic.id}/children/2.json", params: { sort: sort, depth: 1 }
        expect(response.status).to eq(200)
        expect(response.body).to include("visible deep child")
        expect(response.body).not_to include("zanzibar")
      end
    end

    it "hides posts in user activity" do
      UserActionManager.enable
      [hidden_reply, banned_op].each { |p| UserActionManager.post_created(p) }
      UserActionManager.topic_created(banned_topic)
      get "/user_actions.json", params: { username: banned.username, filter: "4,5" }
      expect(response.parsed_body["user_actions"]).to be_blank
      sign_in(banned)
      get "/user_actions.json", params: { username: banned.username, filter: "4,5" }
      expect(response.parsed_body["user_actions"]).to be_present
    end

    it "hides posts in the profile summary and topic list" do
      get "/u/#{banned.username}/summary.json"
      expect(response.body).not_to match(/zanzibar/i)
      get "/topics/created-by/#{banned.username}.json"
      expect(response.body).not_to match(/zanzibar/i)
    end

    it "hides posts in the latest posts feeds" do
      get "/posts.json"
      expect(response.status).to eq(200)
      expect(response.body).to include("perfectly visible")
      expect(response.body).not_to include("zanzibar")
      get "/u/#{banned.username}/activity.json"
      expect(response.body).not_to include("zanzibar")
    end

    it "does not count hidden topics as new" do
      reports = ->(user) { TopicTrackingState.report(user).map(&:topic_id) }
      expect(reports.call(viewer)).to include(topic.id)
      expect(reports.call(viewer)).not_to include(banned_topic.id)
      expect(reports.call(moderator)).not_to include(banned_topic.id)
      SiteSetting.shadowban_show_to_staff = true
      expect(reports.call(moderator)).to include(banned_topic.id)
      expect(reports.call(viewer)).not_to include(banned_topic.id)
    end

    it "hides posts and topics in digests" do
      Topic.update_all(created_at: 1.day.ago)
      ids = Topic.for_digest(viewer, 1.year.ago, include_tl0: true).pluck(:id)
      expect(ids).to include(topic.id)
      expect(ids).not_to include(banned_topic.id)
      ids = Post.for_mailing_list(viewer, 1.year.ago).pluck(:id)
      expect(ids).to include(visible_reply.id)
      expect(ids).not_to include(hidden_reply.id)
    end

    it "keeps showing posts whose author was deleted" do
      visible_reply.update_columns(user_id: nil)
      topic.update_columns(user_id: nil)
      expect(stream_ids).to contain_exactly(op.id, visible_reply.id)
      expect(latest_ids).to contain_exactly(topic.id)
    end

    it "never features banned topics on the categories page" do
      SiteSetting.shadowban_show_to_staff = true
      category = Fabricate(:category)
      banned_topic.update_columns(category_id: category.id)
      topic.update_columns(category_id: category.id)
      CategoryFeaturedTopic.feature_topics_for(category)
      expect(CategoryFeaturedTopic.where(category: category).pluck(:topic_id)).to eq([topic.id])
    end
  end

  describe "the label for staff" do
    fab!(:admin)

    def labelled(path = "/t/#{topic.slug}/#{topic.id}.json")
      get path
      expect(response.status).to eq(200)
      response.parsed_body["post_stream"]["posts"].filter_map { |p| p["id"] if p["shadowbanned"] }
    end

    it "is on marked posts only, for all staff, also after the shadowban" do
      SiteSetting.shadowban_show_to_staff = true
      ban.lift!(moderator)
      [admin, moderator].each do |staff|
        sign_in(staff)
        expect(labelled).to eq([hidden_reply.id])
        expect(labelled("/t/#{banned_topic.slug}/#{banned_topic.id}.json")).to eq([banned_op.id])
        get "/posts/#{hidden_reply.id}.json"
        expect(response.parsed_body["shadowbanned"]).to eq(true)
        get "/posts/#{visible_reply.id}.json"
        expect(response.parsed_body).not_to have_key("shadowbanned")
      end
    end

    it "is there when staff only see the post through a direct link" do
      sign_in(moderator)
      path = "/t/#{topic.slug}/#{topic.id}/#{hidden_reply.post_number}.json"
      expect(labelled).to be_empty
      expect(labelled(path)).to eq([hidden_reply.id])
    end

    it "is in the nested view" do
      SiteSetting.nested_replies_enabled = true
      SiteSetting.shadowban_show_to_staff = true
      sign_in(moderator)
      get "/n/#{topic.slug}/#{topic.id}.json"
      expect(response.status).to eq(200)
      expect(response.body.scan('"shadowbanned":true').size).to eq(1)
    end

    it "is never sent to anybody else" do
      path = "/t/#{topic.slug}/#{topic.id}/#{hidden_reply.post_number}.json"
      [banned, viewer].each do |user|
        sign_in(user)
        get path
        expect(response.body).to include("zanzibar")
        expect(response.body).not_to include("shadowban")
      end
    end

    it "disappears with the plugin" do
      SiteSetting.shadowban_enabled = false
      sign_in(moderator)
      expect(labelled).to be_empty
    end
  end

  describe "private messages" do
    before { Jobs.run_immediately! }

    def message(from, raw: "zanzibar private message text", **to)
      PostCreator.create!(
        from,
        title: "A private message about something",
        raw: raw,
        archetype: Archetype.private_message,
        **to,
      )
    end

    def inbox_ids(user)
      sign_in(user)
      get "/topics/private-messages/#{user.username}.json"
      expect(response.status).to eq(200)
      response.parsed_body["topic_list"]["topics"].map { |t| t["id"] }
    end

    it "hides messages to other users" do
      post = nil
      expect { post = message(banned, target_usernames: viewer.username) }.not_to change {
        viewer.notifications.count
      }
      expect(inbox_ids(viewer)).not_to include(post.topic_id)
      expect(PrivateMessageTopicTrackingState.report(viewer).map(&:topic_id)).to be_blank

      sign_in(banned)
      get "/topics/private-messages-sent/#{banned.username}.json"
      expect(response.parsed_body["topic_list"]["topics"].map { |t| t["id"] }).to eq(
        [post.topic_id],
      )
    end

    it "opens hidden messages through a direct link, for their recipients only" do
      post = message(banned, target_usernames: viewer.username)
      sign_in(viewer)
      expect(stream_ids("/t/#{post.topic_id}.json")).to eq([post.id])
      sign_in(author)
      get "/t/#{post.topic_id}.json"
      expect(response.status).to eq(404)
    end

    it "hides replies in messages with other users" do
      first = message(author, raw: "Hello, how are you today?", target_usernames: banned.username)
      reply = nil
      expect do
        reply = PostCreator.create!(banned, topic_id: first.topic_id, raw: "A rude private answer")
      end.not_to change { author.notifications.count }
      sign_in(author)
      expect(stream_ids("/t/#{first.topic_id}.json")).to eq([first.id])
      sign_in(banned)
      expect(stream_ids("/t/#{first.topic_id}.json")).to eq([first.id, reply.id])
    end

    it "delivers messages to staff" do
      post = nil
      expect { post = message(banned, target_usernames: moderator.username) }.to change {
        moderator.notifications.count
      }
      expect(inbox_ids(moderator)).to include(post.topic_id)
      expect(stream_ids("/t/#{post.topic_id}.json")).to eq([post.id])
    end

    it "delivers messages to staff groups" do
      Group.refresh_automatic_groups!
      Group[:moderators].update!(messageable_level: Group::ALIAS_LEVELS[:everyone])
      post = message(banned, target_group_names: "moderators")
      expect(DiscourseShadowban).not_to be_marked(post)
    end

    it "hides messages to staff and other users together" do
      post = message(banned, target_usernames: "#{moderator.username},#{viewer.username}")
      expect(DiscourseShadowban).to be_marked(post)
      expect(inbox_ids(viewer)).not_to include(post.topic_id)
    end
  end

  describe "direct links" do
    before { sign_in(viewer) }

    def shadowbanned_reply(raw, reply_to: nil)
      PostCreator.create!(banned, topic_id: topic.id, raw: raw, reply_to_post_number: reply_to)
    end

    it "shows a topic with all of its author's posts" do
      second = PostCreator.create!(banned, topic_id: banned_topic.id, raw: "More from the author")
      expect(stream_ids("/t/#{banned_topic.id}.json")).to eq([banned_op.id, second.id])
      get "/t/#{banned_topic.slug}/#{banned_topic.id}"
      expect(response.body).to include("zanzibar secret opening post")
      sign_out
      expect(stream_ids("/t/#{banned_topic.id}.json")).to eq([banned_op.id, second.id])
    end

    it "shows the linked reply, and only that one" do
      other = shadowbanned_reply("zanzibar second secret reply")
      expect(stream_ids).not_to include(hidden_reply.id, other.id)
      expect(stream_ids("/t/#{topic.id}/#{hidden_reply.post_number}.json")).to contain_exactly(
        op.id,
        visible_reply.id,
        hidden_reply.id,
      )
      sign_out
      get "/t/#{topic.slug}/#{topic.id}/#{other.post_number}"
      expect(response.body).to include("zanzibar second secret reply")
      expect(response.body).not_to include("zanzibar secret reply content")
    end

    it "shows single posts" do
      %W[
        /posts/#{hidden_reply.id}.json
        /posts/by_number/#{topic.id}/#{hidden_reply.post_number}.json
        /raw/#{topic.id}/#{hidden_reply.post_number}
      ].each do |path|
        get path
        expect(response.status).to eq(200)
        expect(response.body).to include("zanzibar secret reply")
      end
    end

    it "does not reveal a reply when a topic list resumes at it" do
      Fabricate(:post, topic: topic, user: author, raw: "A newer visible post here")
      read = visible_reply.post_number
      TopicUser.change(viewer.id, topic.id, last_read_post_number: read)
      path = "/t/#{topic.id}/#{hidden_reply.post_number}.json"
      expect(hidden_reply.post_number).to eq(read + 1)
      expect(stream_ids(path)).not_to include(hidden_reply.id)

      TopicUser.change(viewer.id, topic.id, last_read_post_number: read + 2)
      expect(stream_ids(path)).to include(hidden_reply.id)
    end

    it "shows the linked reply when everything visible was read" do
      TopicUser.change(viewer.id, topic.id, last_read_post_number: visible_reply.post_number)
      expect(stream_ids("/t/#{topic.id}/#{hidden_reply.post_number}.json")).to include(
        hidden_reply.id,
      )
    end

    it "shows the linked reply in the nested view" do
      SiteSetting.nested_replies_enabled = true
      child = shadowbanned_reply("zanzibar nested child", reply_to: visible_reply.post_number)
      get "/n/#{topic.slug}/#{topic.id}/context/#{child.post_number}.json", params: { sort: "top" }
      expect(response.status).to eq(200)
      expect(response.body).to include("zanzibar nested child")
      expect(response.body).not_to include("zanzibar secret reply content")
    end
  end

  describe "creating posts" do
    before { Jobs.run_immediately! }

    def reply_as(user, raw: "Hello @#{author.username}, this is a new reply")
      PostCreator.create!(user, topic_id: topic.id, raw: raw, reply_to_post_number: 1)
    end

    it "notifies for normal users only" do
      expect { reply_as(viewer) }.to change { author.notifications.count }
      expect {
        reply_as(banned, raw: "Another reply for @#{author.username} to read")
      }.not_to change { author.notifications.count }
    end

    it "still notifies the banned user about their own post" do
      PostActionNotifier.enable
      expect { PostActionCreator.like(moderator, hidden_reply) }.to change {
        banned.notifications.count
      }
    end

    it "does not bump the topic or change the last poster" do
      topic.update_columns(bumped_at: 1.day.ago, last_post_user_id: viewer.id)
      expect { reply_as(banned) }.not_to change { topic.reload.bumped_at }
      expect(topic.last_post_user_id).to eq(viewer.id)
      expect { reply_as(viewer) }.to change { topic.reload.bumped_at }
    end

    it "does not make the topic unread or raise its reply count" do
      TopicUser.change(
        viewer.id,
        topic.id,
        last_read_post_number: topic.reload.highest_post_number,
        notification_level: NotificationLevels.all[:tracking],
      )
      count = topic.posts_count
      reply_as(banned)
      sign_in(viewer)
      get "/latest.json"
      row = response.parsed_body["topic_list"]["topics"].find { |t| t["id"] == topic.id }
      expect(row["unread_posts"].to_i).to eq(0)
      expect(row["posts_count"]).to eq(count)
    end

    it "keeps the counters right when core recounts the topic" do
      reply_as(viewer)
      Topic.reset_highest(topic.id)
      before = topic.reload.slice(:highest_post_number, :posts_count, :last_post_user_id)
      reply_as(banned)
      Topic.reset_highest(topic.id)
      expect(topic.reload.slice(*before.keys)).to eq(before)
      Topic.reset_all_highest!
      expect(topic.reload.slice(*before.keys)).to eq(before)
    end

    it "gives the next post a new number" do
      SiteSetting.shadowban_show_to_staff = [true, false].sample
      first = reply_as(banned)
      second = reply_as(viewer, raw: "The next visible reply in the topic")
      expect(second.post_number).to eq(first.post_number + 1)
      expect(topic.reload.highest_post_number).to eq(second.post_number)
    end

    it "does not raise the reply count of the post it replies to" do
      expect { reply_as(banned) }.not_to change { op.reload.reply_count }
      expect { reply_as(viewer, raw: "A reply that should be counted") }.to change {
        op.reload.reply_count
      }.by(1)
    end

    it "does not email the post to users in mailing list mode" do
      Jobs.run_later!
      reply_as(banned)
      expect_not_enqueued_with(job: :notify_mailing_list_subscribers)
      expect_not_enqueued_with(job: :post_update_topic_tracking_state)
      reply_as(viewer, raw: "A reply that should be emailed")
      expect_job_enqueued(job: :notify_mailing_list_subscribers)
    end

    it "keeps counters normal in the banned user's own topic" do
      post =
        PostCreator.create!(banned, title: "Yet another topic to look at", raw: "Some text here")
      PostCreator.create!(banned, topic_id: post.topic_id, raw: "And here is a follow up")
      own = post.topic.reload
      expect(own.posts_count).to eq(2)
      expect(own.highest_post_number).to eq(2)
      expect(own.last_posted_at).to be_present
    end

    it "lets a banned user open a topic they created" do
      post =
        PostCreator.create!(banned, title: "A brand new topic to look at", raw: "Some text here")
      sign_in(banned)
      get "/t/#{post.topic_id}.json"
      expect(response.status).to eq(200)
      expect(latest_ids).to include(post.topic_id)
    end

    it "does not announce the post to others live" do
      messages = MessageBus.track_publish("/topic/#{topic.id}") { reply_as(banned) }
      created = messages.select { |m| m.data[:type] == :created }
      expect(created.map(&:user_ids)).to all(eq([banned.id]))
      expect(created).to be_present

      SiteSetting.shadowban_show_to_staff = true
      messages =
        MessageBus.track_publish("/topic/#{topic.id}") do
          reply_as(banned, raw: "A second reply that staff can see")
        end
      created = messages.find { |m| m.data[:type] == :created }
      expect(created.user_ids).to include(banned.id, moderator.id)
      expect(created.user_ids).not_to include(viewer.id)
    end
  end
end
