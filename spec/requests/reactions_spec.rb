# frozen_string_literal: true

RSpec.describe "Likes and reactions during a shadowban" do
  fab!(:admin)
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:other_user) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:target_post, :post)

  let(:like_id) { PostActionType::LIKE_POST_ACTION_ID }

  before do
    SiteSetting.shadowban_enabled = true
    Jobs.run_immediately!
    PostActionNotifier.enable
  end

  def shadowban
    DiscourseShadowban::Ban.create!(
      user: user,
      created_by: admin,
      reason: "x",
      ends_at: 1.day.from_now,
    )
  end

  def like(target = target_post)
    post "/post_actions.json", params: { id: target.id, post_action_type_id: like_id }
  end

  def unlike(target = target_post)
    delete "/post_actions/#{target.id}.json", params: { post_action_type_id: like_id }
  end

  def like_summary
    response.parsed_body["actions_summary"].find { |action| action["id"] == like_id }
  end

  def pm_with(recipient)
    topic = Fabricate(:private_message_topic, user: recipient, recipient: user)
    Fabricate(:post, topic: topic, user: recipient)
  end

  describe "likes" do
    it "looks normal to the user, without a trace for anybody else" do
      PostActionCreator.like(other_user, target_post)
      shadowban
      sign_in(user)

      messages =
        MessageBus.track_publish do
          expect { like }.not_to change {
            [PostAction.count, UserAction.count, Notification.count, target_post.reload.like_count]
          }
        end
      expect(response.status).to eq(200)
      expect(like_summary).to include("count" => 2, "acted" => true, "can_undo" => true)
      expect(like_summary).not_to have_key("can_act")
      expect(messages).to be_empty

      unlike
      expect(response.status).to eq(200)
      expect(like_summary).to include("count" => 1, "can_act" => true)
      expect(like_summary).not_to have_key("acted")
    end

    it "still refuses what is not allowed" do
      shadowban
      sign_in(user)
      like(Fabricate(:post, user: user))
      expect(response.status).to eq(403)
      like(Fabricate(:post, topic: Fabricate(:topic, archived: true)))
      expect(response.status).to eq(403)
    end

    it "removes a like from before the shadowban" do
      PostActionCreator.like(user, target_post)
      shadowban
      sign_in(user)
      expect { unlike }.to change { target_post.reload.like_count }.by(-1)
    end

    it "keeps flags working" do
      shadowban
      sign_in(user)
      post "/post_actions.json",
           params: {
             id: target_post.id,
             post_action_type_id: PostActionType.types[:spam],
           }
      expect(response.status).to eq(200)
      expect(ReviewableFlaggedPost.where(target: target_post)).to exist
    end

    it "keeps likes in messages with staff only" do
      shadowban
      sign_in(user)
      expect { like(pm_with(admin)) }.to change { PostAction.count }.by(1)
      expect { like(pm_with(other_user)) }.not_to change { PostAction.count }
    end

    it "works normally for others, after the shadowban and with the plugin disabled" do
      ban = shadowban
      sign_in(other_user)
      expect { like }.to change { PostAction.count }.by(1)

      sign_in(user)
      SiteSetting.shadowban_enabled = false
      expect { like }.to change { PostAction.count }.by(1)
      expect { unlike }.to change { target_post.reload.like_count }.by(-1)
      SiteSetting.shadowban_enabled = true

      ban.lift!(admin)
      expect { like(Fabricate(:post)) }.to change { PostAction.count }.by(1)
    end
  end

  describe "reactions" do
    before do
      skip("discourse-reactions is not installed") if !defined?(DiscourseReactions)
      SiteSetting.discourse_reactions_enabled = true
      SiteSetting.discourse_reactions_enabled_reactions = "laughing|open_mouth|cry"
    end

    def toggle(reaction, target = target_post)
      put "/discourse-reactions/posts/#{target.id}/custom-reactions/#{reaction}/toggle.json"
    end

    def stored
      [DiscourseReactions::ReactionUser.count, DiscourseReactions::Reaction.count, PostAction.count]
    end

    it "accepts them without a trace" do
      shadowban
      sign_in(user)
      messages =
        MessageBus.track_publish do
          # The third removes it again, and the last is stored as a like
          %w[laughing cry cry heart].each do |reaction|
            expect { toggle(reaction) }.not_to change { [stored, Notification.count] }
            expect(response.status).to eq(200)
          end
        end
      expect(messages).to be_empty
    end

    it "still refuses what is not allowed" do
      shadowban
      sign_in(user)
      toggle("not_an_emoji")
      expect(response.status).to eq(422)
      toggle("laughing", Fabricate(:post, user: user))
      expect(response.status).to eq(403)
    end

    it "removes a reaction from before the shadowban, but does not replace it" do
      sign_in(user)
      toggle("laughing")
      shadowban
      before = stored
      expect(before.first).to eq(1)

      toggle("cry")
      expect(stored).to eq(before)
      toggle("laughing")
      expect(DiscourseReactions::ReactionUser.count).to eq(0)
    end

    it "keeps reactions in messages with staff only" do
      shadowban
      sign_in(user)
      expect { toggle("laughing", pm_with(admin)) }.to change { stored.first }.by(1)
      expect { toggle("laughing", pm_with(other_user)) }.not_to change { stored.first }
    end

    it "works normally for others and after the shadowban" do
      ban = shadowban
      sign_in(other_user)
      expect { toggle("laughing") }.to change { stored.first }.by(1)
      ban.lift!(admin)
      sign_in(user)
      expect { toggle("laughing") }.to change { stored.first }.by(1)
    end
  end
end
