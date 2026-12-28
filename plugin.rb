# frozen_string_literal: true

# name: discourse-shadowban
# about: Hide a user's posts from everybody else
# version: 0.2.0
# authors: Crius - Inspired by Michael Howell (notriddle)
# url: https://github.com/netgamers-forum/discourse-shadowban
# required_version: 2026.7.0

enabled_site_setting :shadowban_enabled

after_initialize do
  require_relative "lib/discourse_shadowban"
  require_relative "lib/discourse_shadowban/extensions"

  reloadable_patch do
    # Reading
    ::TopicView.prepend(DiscourseShadowban::TopicViewExtension)
    ::TopicQuery.prepend(DiscourseShadowban::TopicQueryExtension)
    ::NestedReplies::TreeLoader.prepend(DiscourseShadowban::TreeLoaderExtension)
    ::Guardian.prepend(DiscourseShadowban::GuardianExtension)
    # Only in 2027.1 and later
    if ::Guardian.method_defined?(:filter_visible_posts)
      ::Guardian.prepend(DiscourseShadowban::GuardianScopeExtension)
    end
    ::Search.prepend(DiscourseShadowban::SearchExtension)
    ::PostsController.prepend(DiscourseShadowban::PostsControllerExtension)
    ::UserSummary.prepend(DiscourseShadowban::UserSummaryExtension)
    ::UserAction.singleton_class.prepend(DiscourseShadowban::UserActionExtension)

    # Notifications, emails and live updates
    ::PostAlerter.prepend(DiscourseShadowban::PostAlerterExtension)
    ::PostJobsEnqueuer.prepend(DiscourseShadowban::PostJobsEnqueuerExtension)
    ::Post.prepend(DiscourseShadowban::PostExtension)
    ::Post.singleton_class.prepend(DiscourseShadowban::PostClassExtension)

    # Topic and user counters
    ::Topic.singleton_class.prepend(DiscourseShadowban::TopicClassExtension)
    ::PostCreator.prepend(DiscourseShadowban::PostCreatorExtension)
    ::PostCreator.singleton_class.prepend(DiscourseShadowban::PostCreatorClassExtension)
  end

  register_modifier(:topic_query_create_list_topics) do |topics, _options, topic_query|
    if topics.is_a?(ActiveRecord::Relation)
      DiscourseShadowban.filter(topics, "topics.user_id", topic_query.user)
    else
      topics
    end
  end

  # Otherwise a user could escape the shadowban by changing their username
  on(:username_changed) do |old_username, new_username|
    names = SiteSetting.shadowban_users.split("|")
    old_name = User.normalize_username(old_username)
    if names.any? { |name| User.normalize_username(name) == old_name }
      names.map! { |name| User.normalize_username(name) == old_name ? new_username : name }
      SiteSetting.shadowban_users = names.join("|")
    end
  end
end
