# frozen_string_literal: true

RSpec.describe "Shadowbanning from the interface" do
  fab!(:admin)
  fab!(:moderator)
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:post) { Fabricate(:post, user: user) }

  let(:reason_field) { ".shadowban-user-modal .shadowban-reason" }
  let(:durations) do
    PageObjects::Components::SelectKit.new(".shadowban-user-modal .future-date-input-selector")
  end

  before { SiteSetting.shadowban_enabled = true }

  def active_ban
    DiscourseShadowban::Ban.active.find_by(user_id: user.id)
  end

  it "starts and lifts a shadowban on the admin page" do
    sign_in(admin)
    visit("/admin/users/#{user.id}/#{user.username}")
    find(".start-shadowban").click

    expect(page).to have_css(".shadowban-reason-notice", text: "Only staff can see")
    expect(page).to have_css(".perform-shadowban[disabled]")
    durations.expand
    expect(durations).to have_option_value("two_weeks")
    expect(durations).to have_no_option_value("two_months")
    expect(durations).to have_no_option_value("forever")
    durations.select_row_by_value("shadowban_one_month")
    expect(page).to have_css(".perform-shadowban[disabled]")
    find(reason_field).fill_in(with: "Being rude")
    find(".perform-shadowban").click

    expect(page).to have_css(".shadowban-current-reason", text: "Being rude")
    expect(page).to have_no_css(".shadowban-user-modal")
    expect(active_ban).to have_attributes(reason: "Being rude", created_by: admin)
    expect(active_ban.ends_at).to be_within(1.hour).of(1.month.from_now)

    page.refresh
    expect(page).to have_css(".shadowban-current-reason", text: "Being rude")
    find(".lift-shadowban").click
    expect(page).to have_css(".start-shadowban")
    expect(active_ban).to eq(nil)
  end

  it "warns that the user will read the reason" do
    SiteSetting.shadowban_send_message = true
    SiteSetting.shadowban_message_delay_days = 45
    sign_in(admin)
    visit("/admin/users/#{user.id}/#{user.username}")
    find(".start-shadowban").click

    expect(page).to have_css(
      ".shadowban-reason-notice.alert-warning",
      text: "#{user.username} will read this reason: it is sent to them 45 days after",
    )
    durations.expand
    durations.select_row_by_value("tomorrow")
    find(reason_field).fill_in(with: "Being rude")
    find(".perform-shadowban").click
    expect(page).to have_css(".shadowban-current-reason")
    expect(active_ban.send_message).to eq(true)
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

  it "is not offered to moderators by default" do
    sign_in(moderator)
    visit("/admin/users/#{user.id}/#{user.username}")
    expect(page).to have_css(".silence-user")
    expect(page).to have_no_css(".shadowban-controls")
  end
end
