# frozen_string_literal: true

RSpec.describe "Reacting while shadowbanned" do
  fab!(:admin)
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:post)

  before do
    SiteSetting.shadowban_enabled = true
    DiscourseShadowban::Ban.create!(
      user: user,
      created_by: admin,
      reason: "x",
      ends_at: 1.day.from_now,
    )
    sign_in(user)
  end

  it "shows reactions until the page is loaded again" do
    skip("discourse-reactions is not installed") if !defined?(DiscourseReactions)
    SiteSetting.discourse_reactions_enabled = true
    button = "#discourse-reactions-actions-#{post.id}-right"
    reacted = "#post_1 .discourse-reactions-actions.has-reacted"

    visit(post.url)
    find("#{button} .discourse-reactions-reaction-button").click
    expect(page).to have_css(reacted)
    expect(page).to have_no_css(".dialog-body")

    find("#{button} .discourse-reactions-reaction-button").click
    expect(page).to have_no_css(reacted)
    find("#{button} .discourse-reactions-reaction-button").click
    expect(page).to have_css(reacted)
    expect(page).to have_no_css(".dialog-body")

    page.refresh
    expect(page).to have_css(button)
    expect(page).to have_no_css(reacted)
    expect(PostAction.count).to eq(0)
  end

  it "shows likes until the page is loaded again" do
    SiteSetting.discourse_reactions_enabled = false if defined?(DiscourseReactions)

    visit(post.url)
    find("#post_1 .toggle-like").click
    expect(page).to have_css("#post_1 .toggle-like.has-like")
    find("#post_1 .toggle-like").click
    expect(page).to have_css("#post_1 .toggle-like:not(.has-like)")
    find("#post_1 .toggle-like").click
    expect(page).to have_css("#post_1 .toggle-like.has-like")
    expect(page).to have_no_css(".dialog-body")

    page.refresh
    expect(page).to have_css("#post_1 .toggle-like:not(.has-like)")
    expect(PostAction.count).to eq(0)
  end
end
