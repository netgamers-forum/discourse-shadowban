# frozen_string_literal: true

RSpec.describe "Shadowbanning from the interface" do
  fab!(:admin)
  fab!(:moderator)
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:post) { Fabricate(:post, user: user) }

  let(:notice) { ".shadowban-user-modal .penalty-reason-visibility" }
  let(:reason_field) { ".shadowban-user-modal .shadowban-reason" }
  let(:durations) do
    PageObjects::Components::SelectKit.new(".shadowban-user-modal .future-date-input-selector")
  end

  before { SiteSetting.shadowban_enabled = true }

  def active_ban
    DiscourseShadowban::Ban.active.find_by(user_id: user.id)
  end

  def visit_admin_page
    visit("/admin/users/#{user.id}/#{user.username}")
  end

  # The labels of the rows about penalties, from top to bottom
  def penalty_rows
    all(".details .display-row > .field").map(&:text).grep(/suspended|shadowbanned|silenced/i)
  end

  it "starts and lifts a shadowban next to the other penalties" do
    sign_in(admin)
    visit_admin_page
    expect(page).to have_css(".start-shadowban")
    expect(penalty_rows).to eq(%w[Suspended? Shadowbanned? Silenced?])
    find(".start-shadowban").click

    expect(page).to have_css(notice, text: "will only be visible to staff")
    expect(page).to have_css(".penalty-history", text: "shadowbanned 0 times")
    expect(page).to have_css(".perform-shadowban[disabled]")
    durations.expand
    expect(durations).to have_option_value("two_weeks")
    expect(durations).to have_no_option_value("two_months")
    expect(durations).to have_no_option_value("forever")
    durations.select_row_by_value("shadowban_one_month")
    expect(page).to have_css(".perform-shadowban[disabled]")
    find(reason_field).fill_in(with: "Being rude")
    find(".perform-shadowban").click

    expect(page).to have_css(".shadowban-info .full-reason", text: "Being rude")
    expect(page).to have_css(".shadowban-info .value", text: admin.username)
    expect(page).to have_no_css(".shadowban-user-modal")
    expect(active_ban).to have_attributes(reason: "Being rude", created_by: admin)
    expect(active_ban.ends_at).to be_within(1.hour).of(1.month.from_now)

    page.refresh
    expect(page).to have_css(".shadowban-info .full-reason", text: "Being rude")
    find(".lift-shadowban").click
    expect(page).to have_css(".start-shadowban")
    expect(page).to have_no_css(".shadowban-info")
    expect(active_ban).to eq(nil)
  end

  it "keeps its place when the user is suspended or silenced too" do
    UserSuspender.new(user, suspended_till: 1.day.from_now, reason: "x", by_user: admin).suspend
    UserSilencer.new(user, admin, silenced_till: 1.day.from_now, reason: "x").silence
    sign_in(admin)
    visit_admin_page
    expect(page).to have_css(".start-shadowban")
    expect(penalty_rows).to eq(
      ["Suspended?", "Suspended by", "Shadowbanned?", "Silenced?", "Silenced By"],
    )

    find(".unsuspend-user").click
    expect(page).to have_css(".suspend-user")
    find(".unsilence-user").click
    expect(page).to have_css(".silence-user")
    expect(penalty_rows).to eq(%w[Suspended? Shadowbanned? Silenced?])
  end

  it "warns that the user will read the reason" do
    SiteSetting.shadowban_send_message = true
    SiteSetting.shadowban_message_delay_days = 45
    sign_in(admin)
    visit_admin_page
    find(".start-shadowban").click

    expect(page).to have_css(
      "#{notice}.alert-warning",
      text: "will be sent to the user in a private message, 45 days after the shadowban ends",
    )
    durations.expand
    durations.select_row_by_value("tomorrow")
    find(reason_field).fill_in(with: "Being rude")
    find(".perform-shadowban").click
    expect(page).to have_css(".shadowban-info")
    expect(active_ban).to have_attributes(send_message: true, reason: "Being rude")
  end

  it "starts a shadowban from a post" do
    SiteSetting.shadowban_allow_moderators = true
    sign_in(moderator)
    visit(post.url)
    find("#post_1 .show-more-actions").click if page.has_css?("#post_1 .show-more-actions", wait: 2)
    find("#post_1 .show-post-admin-menu").click
    find(".shadowban-user").click
    durations.expand
    durations.select_row_by_value("tomorrow")
    find(reason_field).fill_in(with: "Being rude")
    find(".perform-shadowban").click

    expect(page).to have_css(".fk-d-default-toast", text: user.username)
    expect(active_ban).to have_attributes(created_by: moderator)
  end

  it "labels marked posts for all staff" do
    SiteSetting.shadowban_show_to_staff = true
    reply = Fabricate(:post, topic: post.topic, user: user)
    DiscourseShadowban::MarkedPost.mark!(reply)
    label = ".first.username .shadowban-post-label"

    sign_in(moderator)
    visit(post.url)
    expect(page).to have_css("#post_2 #{label}", text: "sent while shadowbanned", count: 1)
    expect(page).to have_no_css("#post_1 .shadowban-post-label")

    sign_in(user)
    visit(post.url)
    expect(page).to have_css("#post_2")
    expect(page).to have_no_css(".shadowban-post-label")
  end

  it "shows the whole label on phones", mobile: true do
    SiteSetting.shadowban_show_to_staff = true
    DiscourseShadowban::MarkedPost.mark!(post)
    sign_in(moderator)
    visit(post.url)
    expect(page).to have_css("#post_1 .shadowban-post-label")
    overflow = page.evaluate_script(<<~JS)
      (() => {
        const label = document.querySelector("#post_1 .shadowban-post-label");
        const names = label.closest(".names");
        return label.getBoundingClientRect().right - names.getBoundingClientRect().right;
      })()
    JS
    expect(overflow).to be <= 1
  end

  it "is not offered to moderators by default" do
    sign_in(moderator)
    visit_admin_page
    expect(page).to have_css(".silence-user")
    expect(page).to have_no_css(".shadowban-controls")
  end
end
