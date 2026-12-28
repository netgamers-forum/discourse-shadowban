# frozen_string_literal: true

# name: discourse-shadowban
# about: Hide a user's posts from everybody else
# version: 0.3.0
# authors: Crius - Inspired by Michael Howell (notriddle)
# url: https://github.com/netgamers-forum/discourse-shadowban
# required_version: 2026.7.0

enabled_site_setting :shadowban_enabled

register_svg_icon "user-secret"
register_asset "stylesheets/shadowban.scss"

after_initialize do
  require_relative "lib/discourse_shadowban"
  require_relative "app/models/discourse_shadowban/ban"
  require_relative "app/models/discourse_shadowban/marked_post"
  require_relative "app/controllers/discourse_shadowban/bans_controller"
  require_relative "app/jobs/scheduled/send_shadowban_messages"
  require_relative "lib/discourse_shadowban/extensions"

  reloadable_patch do
    # Reading
    ::TopicView.prepend(DiscourseShadowban::TopicViewExtension)
    ::TopicQuery.prepend(DiscourseShadowban::TopicQueryExtension)
    ::NestedReplies::TreeLoader.prepend(DiscourseShadowban::TreeLoaderExtension)
    ::NestedTopic::ShowContext.prepend(DiscourseShadowban::ShowContextExtension)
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
    ::TopicTrackingState.singleton_class.prepend(DiscourseShadowban::TopicTrackingStateExtension)
    ::Post.prepend(DiscourseShadowban::PostExtension)
    ::Post.singleton_class.prepend(DiscourseShadowban::PostClassExtension)

    # Likes and reactions
    ::PostActionCreator.prepend(DiscourseShadowban::PostActionCreatorExtension)
    ::PostActionDestroyer.prepend(DiscourseShadowban::PostActionDestroyerExtension)
    ::PostSerializer.prepend(DiscourseShadowban::PostSerializerExtension)
    if defined?(::DiscourseReactions::ReactionManager)
      ::DiscourseReactions::ReactionManager.prepend(DiscourseShadowban::ReactionManagerExtension)
    end

    # Topic and user counters
    ::Topic.singleton_class.prepend(DiscourseShadowban::TopicClassExtension)
    ::PostCreator.prepend(DiscourseShadowban::PostCreatorExtension)
    ::PostCreator.singleton_class.prepend(DiscourseShadowban::PostCreatorClassExtension)
  end

  register_modifier(:topic_query_create_list_topics) do |topics, _options, topic_query|
    if topics.is_a?(ActiveRecord::Relation)
      DiscourseShadowban.filter_topics(topics, topic_query.user)
    else
      topics
    end
  end

  add_to_class(:guardian, :can_shadowban?) do |target|
    DiscourseShadowban.available_to?(user) && target.present? && target.human? && !target.staff?
  end

  add_to_serializer(
    :current_user,
    :can_shadowban,
    include_condition: -> { DiscourseShadowban.available_to?(object) },
  ) { true }

  # Not a client setting, because everybody can see those
  add_to_serializer(
    :current_user,
    :shadowban_message_delay_days,
    include_condition: -> { DiscourseShadowban.available_to?(object) },
  ) { DiscourseShadowban.message_delay_days }

  add_to_serializer(:admin_detailed_user, :can_shadowban) { scope.can_shadowban?(object) }

  add_to_serializer(
    :admin_detailed_user,
    :shadowban,
    include_condition: -> { scope.can_shadowban?(object) },
  ) { DiscourseShadowban.ban_info(object) }

  # Shown next to the number of times the user was suspended and silenced
  add_to_serializer(
    :admin_detailed_user,
    :shadowban_count,
    include_condition: -> { scope.can_shadowban?(object) },
  ) do
    period = TrustLevel3Requirements::FORGIVENESS_PERIOD
    DiscourseShadowban::Ban.where(user_id: object.id, created_at: period.ago..).count
  end

  # Labels the post for all staff, also those who cannot shadowban
  add_to_serializer(
    :post,
    :shadowbanned,
    include_condition: -> do
      scope.is_staff? && scope.user.human? &&
        (
          if @topic_view
            @topic_view.shadowban_marked_post_ids.include?(object.id)
          else
            DiscourseShadowban.marked?(object)
          end
        )
    end,
  ) { true }

  Discourse::Application.routes.append do
    scope "/shadowban", constraints: { user_id: /\d+/ } do
      post "/:user_id" => "discourse_shadowban/bans#create"
      delete "/:user_id" => "discourse_shadowban/bans#destroy"
    end
  end

  add_model_callback(:post, :after_create) do
    DiscourseShadowban::MarkedPost.mark!(self) if DiscourseShadowban.should_mark?(self)
  end

  on(:user_destroyed) { |user| DiscourseShadowban::Ban.where(user_id: user.id).delete_all }
end
