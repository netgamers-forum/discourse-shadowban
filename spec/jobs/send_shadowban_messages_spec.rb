# frozen_string_literal: true

RSpec.describe Jobs::SendShadowbanMessages do
  fab!(:admin)
  fab!(:user)

  before do
    SiteSetting.shadowban_enabled = true
    SiteSetting.shadowban_send_message = true
    freeze_time Time.utc(2027, 2, 1, 12)
  end

  def ban(ends_at: 5.days.from_now, send_message: true, reason: "Being rude", target: user)
    DiscourseShadowban::Ban.create!(
      user: target,
      created_by: admin,
      reason:,
      ends_at:,
      send_message:,
    )
  end

  def messages(target = user)
    described_class.new.execute({})
    Topic
      .private_messages
      .where(subtype: TopicSubtype.system_message)
      .filter { |topic| topic.allowed_users.include?(target) }
  end

  it "tells the user when, how long and why, once" do
    ban(reason: "Being rude\nand 100% %{wrong}")
    freeze_time(5.days.from_now + 29.days)
    expect(messages).to be_empty

    freeze_time(1.day.from_now + 1.minute)
    expect(messages.size).to eq(1)
    post = messages.first.first_post
    expect(post.user).to eq(Discourse.system_user)
    expect(post.raw).to include(
      "shadowbanned for 5 days, from February 1, 2027 to February 6, 2027",
    )
    expect(post.raw).to include("> Being rude\n> and 100% %{wrong}")
    expect(post.topic.allowed_users).to contain_exactly(user, Discourse.system_user)

    freeze_time(1.day.from_now)
    expect(messages.size).to eq(1)
  end

  it "uses the configured delay" do
    SiteSetting.shadowban_message_delay_days = 60
    ban
    freeze_time(64.days.from_now)
    expect(messages).to be_empty
    freeze_time(2.days.from_now)
    expect(messages.size).to eq(1)

    [29, 61].each do |days|
      expect { SiteSetting.shadowban_message_delay_days = days }.to raise_error(
        Discourse::InvalidParameters,
      )
    end
  end

  it "counts from the moment a shadowban was lifted" do
    shadowban = ban(ends_at: 1.month.from_now)
    freeze_time(1.hour.from_now)
    shadowban.lift!(admin)
    freeze_time(30.days.from_now + 1.minute)
    expect(messages.first.first_post.raw).to include("shadowbanned for 1 day, from")
  end

  it "waits while the user is, or was recently, shadowbanned again" do
    ban
    freeze_time(34.days.from_now)
    # Its own reason is private, so this one never leads to a message
    ban(send_message: false, reason: "Private")
    freeze_time(3.days.from_now)
    expect(messages).to be_empty
    freeze_time(30.days.from_now)
    expect(messages).to be_empty
    freeze_time(3.days.from_now)
    expect(messages.size).to eq(1)
    expect(messages.first.first_post.raw).not_to include("Private")
  end

  it "sends nothing for shadowbans with a private reason" do
    ban(send_message: false)
    freeze_time(90.days.from_now)
    expect(messages).to be_empty
  end

  it "sends nothing while the setting or the plugin is off" do
    ban
    freeze_time(40.days.from_now)
    SiteSetting.shadowban_send_message = false
    expect(messages).to be_empty
    SiteSetting.shadowban_send_message = true
    SiteSetting.shadowban_enabled = false
    expect(messages).to be_empty
  end

  it "tries again later if one could not be sent, without holding up the others" do
    other = Fabricate(:user)
    ban
    ban(target: other)
    freeze_time(40.days.from_now)

    SystemMessage
      .stubs(:create_from_system_user)
      .with { |recipient, *| recipient == user }
      .raises(StandardError)
    SystemMessage
      .stubs(:create_from_system_user)
      .with { |recipient, *| recipient == other }
      .returns(nil)
    messages
    pending = DiscourseShadowban::Ban.where(message_sent_at: nil)
    expect(pending.pluck(:user_id)).to eq([user.id])

    SystemMessage.unstub(:create_from_system_user)
    expect(messages.size).to eq(1)
  end

  it "uses the user's language" do
    User.any_instance.stubs(:effective_locale).returns("it")
    ban
    freeze_time(40.days.from_now)
    expect(messages.first.first_post.raw).to match(/febbraio/i)
  end
end
