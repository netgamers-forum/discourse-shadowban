# frozen_string_literal: true

RSpec.describe DiscourseShadowban::BansController do
  fab!(:admin)
  fab!(:moderator)
  fab!(:user)

  before { SiteSetting.shadowban_enabled = true }

  def start(target = user, reason: "Being rude", ends_at: 3.days.from_now.iso8601)
    post "/shadowban/#{target.id}.json", params: { reason: reason, ends_at: ends_at }
  end

  def active?(target = user)
    DiscourseShadowban::Ban.active.exists?(user_id: target.id)
  end

  describe "permissions" do
    it "is for admins only by default" do
      [nil, user, moderator].each do |actor|
        actor ? sign_in(actor) : sign_out
        start
        expect(response.status).to be_in([403, 404])
        expect(active?).to eq(false)
      end

      sign_in(admin)
      start
      expect(response.status).to eq(200)
      expect(active?).to eq(true)
    end

    it "can be opened to moderators" do
      SiteSetting.shadowban_allow_moderators = true
      sign_in(moderator)
      start
      expect(response.status).to eq(200)
      delete "/shadowban/#{user.id}.json"
      expect(response.status).to eq(200)
      expect(active?).to eq(false)

      sign_in(user)
      start(Fabricate(:user))
      expect(response.status).to eq(403)
    end

    it "does not work on staff, bots or unknown users" do
      sign_in(admin)
      [moderator, Fabricate(:admin)].each do |target|
        start(target)
        expect(response.status).to eq(403)
        expect(active?(target)).to eq(false)
      end
      expect(Guardian.new(admin).can_shadowban?(Discourse.system_user)).to eq(false)
      post "/shadowban/999999.json", params: { reason: "x", ends_at: 1.day.from_now.iso8601 }
      expect(response.status).to eq(404)
    end

    it "does not work while the plugin is disabled" do
      SiteSetting.shadowban_enabled = false
      sign_in(admin)
      start
      expect(response.status).to eq(404)
    end
  end

  describe "starting a shadowban" do
    before { sign_in(admin) }

    it "stores who did it, why and until when" do
      freeze_time
      start
      ban = DiscourseShadowban::Ban.last
      expect(ban).to have_attributes(user: user, created_by: admin, reason: "Being rude")
      expect(ban.ends_at).to be_within(1.second).of(3.days.from_now)
      shadowban = response.parsed_body["shadowban"]
      expect(shadowban["reason"]).to eq("Being rude")
      expect(shadowban["created_by"]["username"]).to eq(admin.username)
    end

    it "requires a reason" do
      ["", "   "].each do |reason|
        start(reason: reason)
        expect(response.status).to eq(422)
      end
      expect(active?).to eq(false)
    end

    it "accepts up to a month" do
      start(ends_at: 1.month.from_now.iso8601)
      expect(response.status).to eq(200)
    end

    it "refuses other end dates" do
      [
        (1.month + 1.day).from_now.iso8601,
        1000.years.from_now.iso8601,
        1.hour.ago.iso8601,
        "",
        "forever",
        "2027-99-99",
      ].each do |ends_at|
        start(ends_at: ends_at)
        expect(response.status).to eq(422)
      end
      expect(active?).to eq(false)
    end

    it "refuses a second one while the first is active" do
      start
      start
      expect(response.status).to eq(422)
      expect(DiscourseShadowban::Ban.count).to eq(1)

      freeze_time(4.days.from_now)
      start
      expect(response.status).to eq(200)
    end

    it "does not tell the user" do
      Jobs.run_immediately!
      expect { start }.not_to change { [user.notifications.count, Topic.count] }
      sign_in(user)
      get "/session/current.json"
      expect(response.body).not_to include("shadowban")
      get "/u/#{user.username}.json"
      expect(response.body).not_to include("shadowban")
    end
  end

  describe "the message to the user" do
    before { SiteSetting.shadowban_send_message = true }

    def start_with(send_message)
      post "/shadowban/#{user.id}.json",
           params: {
             reason: "Being rude",
             ends_at: 3.days.from_now.iso8601,
             send_message: send_message,
           }
      expect(response.status).to eq(200)
      DiscourseShadowban::Ban.last.send_message
    end

    it "is planned if the dialog said so" do
      sign_in(admin)
      expect(start_with(true)).to eq(true)
    end

    it "is not planned if the dialog said that the reason is private" do
      sign_in(admin)
      expect(start_with(false)).to eq(false)
    end

    it "is not planned if the setting is off" do
      SiteSetting.shadowban_send_message = false
      sign_in(admin)
      expect(start_with(true)).to eq(false)
    end

    it "is only announced to those who can shadowban" do
      sign_in(admin)
      get "/session/current.json"
      expect(response.parsed_body["current_user"]["shadowban_message_delay_days"]).to eq(30)

      [user, moderator].each do |other|
        sign_in(other)
        get "/session/current.json"
        expect(response.body).not_to include("shadowban")
      end
    end
  end

  describe "lifting a shadowban" do
    before { sign_in(admin) }

    it "ends it and stores who did it" do
      start
      delete "/shadowban/#{user.id}.json"
      expect(response.status).to eq(200)
      expect(response.parsed_body["shadowban"]).to eq(nil)
      expect(active?).to eq(false)
      expect(DiscourseShadowban::Ban.last.lifted_by).to eq(admin)
    end

    it "404s without an active shadowban" do
      delete "/shadowban/#{user.id}.json"
      expect(response.status).to eq(404)
    end
  end

  it "logs both actions" do
    sign_in(admin)
    start
    delete "/shadowban/#{user.id}.json"
    logs = UserHistory.where(custom_type: %w[shadowban_user shadowban_lift]).order(:id)
    expect(logs.pluck(:custom_type)).to eq(%w[shadowban_user shadowban_lift])
    expect(logs.pluck(:acting_user_id).uniq).to eq([admin.id])
    expect(logs.pluck(:subject).uniq).to eq([user.username])
    expect(logs.first.details).to include("Being rude")
  end

  it "shows the shadowban on the admin page, to those who can manage it" do
    sign_in(admin)
    start
    get "/admin/users/#{user.id}.json"
    expect(response.parsed_body["can_shadowban"]).to eq(true)
    expect(response.parsed_body["shadowban"]["reason"]).to eq("Being rude")
    expect(response.parsed_body["shadowban_count"]).to eq(1)

    sign_in(moderator)
    get "/admin/users/#{user.id}.json"
    expect(response.parsed_body["can_shadowban"]).to eq(false)
    expect(response.parsed_body.keys).not_to include("shadowban", "shadowban_count")
  end
end
