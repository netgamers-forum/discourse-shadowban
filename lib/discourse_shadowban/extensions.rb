# frozen_string_literal: true

module ::DiscourseShadowban
  module TopicViewExtension
    # One query for all posts on the page
    def shadowban_marked_post_ids
      @shadowban_marked_post_ids ||= DiscourseShadowban.marked_post_ids(@topic)
    end

    private

    def filter_post_types(posts)
      DiscourseShadowban.filter_posts_in(@topic, super, @user, reveal: shadowban_linked_post)
    end

    def shadowban_linked_post
      return @shadowban_linked_post if defined?(@shadowban_linked_post)
      @shadowban_linked_post = DiscourseShadowban.linked_post_number(@topic, @post_number, @user)
    end
  end

  module TopicQueryExtension
    # Also used without going through create_list, e.g. for category topics
    def default_results(options = {})
      DiscourseShadowban.filter_topics(super, @user)
    end
  end

  # The nested view doesn't use TopicView to load posts. Its queries either go
  # through apply_visibility, or are raw SQL finding ids for load_posts_for_tree.
  module TreeLoaderExtension
    attr_accessor :shadowban_linked_post

    def apply_visibility(scope, **options)
      table = options.fetch(:posts_table, "posts")
      DiscourseShadowban.filter_posts_in(
        topic,
        super,
        guardian.user,
        table: table,
        reveal: shadowban_linked_post,
      )
    end

    def load_posts_for_tree(scope)
      DiscourseShadowban.filter_posts_in(topic, super, guardian.user, reveal: shadowban_linked_post)
    end

    def direct_reply_counts(post_numbers)
      return super if post_numbers.empty? || DiscourseShadowban.sees_everything?(guardian.user)

      scope =
        Post
          .with_deleted
          .where(topic_id: topic.id, reply_to_post_number: post_numbers)
          .where(post_type: visible_post_types)
      DiscourseShadowban
        .filter_posts_in(topic, scope, guardian.user)
        .group(:reply_to_post_number)
        .count
    end
  end

  module ShowContextExtension
    private

    def fetch_target_post(params:, topic_view:, loader:)
      loader.shadowban_linked_post =
        DiscourseShadowban.linked_post_number(
          topic_view.topic,
          params.target_post_number,
          loader.guardian.user,
        )
      super(params: params, topic_view: topic_view, loader: loader)
    end
  end

  module GuardianScopeExtension
    def filter_visible_posts(scope, **)
      is_staff? ? super : DiscourseShadowban.filter_posts(super, user)
    end

    def filter_visible_posts_without_topic_check(scope)
      is_staff? ? super : DiscourseShadowban.filter_posts(super, user)
    end
  end

  module SearchExtension
    private

    def posts_query(...)
      DiscourseShadowban.filter_posts(super, @guardian.user)
    end
  end

  module PostsControllerExtension
    # /posts.json and /posts.rss
    def latest
      DiscourseShadowban.filter_posts(Post.all, current_user).scoping { super }
    end

    def user_posts_feed
      DiscourseShadowban.filter_posts(Post.all, current_user).scoping { super }
    end
  end

  module UserSummaryExtension
    def topics
      DiscourseShadowban.filter_topics(super, @guardian&.user)
    end

    def replies
      DiscourseShadowban.filter_posts(super, @guardian&.user)
    end

    def links
      DiscourseShadowban.filter_posts(super, @guardian&.user)
    end
  end

  module UserActionExtension
    def apply_common_filters(builder, user_id, guardian, ignore_private_messages = false)
      super
      return if DiscourseShadowban.sees_everything?(guardian.user)

      builder.where(<<~SQL, shadowban_viewer_id: guardian.user&.id || 0)
        NOT EXISTS (
          SELECT 1
          FROM shadowban_posts marks
          WHERE marks.user_id <> :shadowban_viewer_id
            AND (marks.post_id = COALESCE(p.id, p2.id) OR marks.hidden_topic_id = t.id)
        )
      SQL
    end
  end

  module PostAlerterExtension
    def create_notification(user, type, post, opts = {})
      super if !DiscourseShadowban.hidden_from?(post, user)
    end
  end

  module PostJobsEnqueuerExtension
    private

    # Updates the new/unread counters of open browsers and sends the post to
    # users in mailing list mode
    def after_post_create
      super if !shadowbanned?
    end

    def after_topic_create
      super if !shadowbanned?
    end

    def shadowbanned?
      DiscourseShadowban.marked?(@post) || DiscourseShadowban.hidden_topic?(@topic)
    end
  end

  # The "New (1)" and "Unread (1)" counters of topics and private messages. Core
  # only uses these filters in queries where "u" is the user reading.
  module TopicTrackingStateExtension
    def new_filter_sql
      "#{super}#{shadowban_hidden_topics_sql}"
    end

    def unread_filter_sql(whisperer: false)
      "#{super}#{shadowban_hidden_topics_sql}"
    end

    private

    def shadowban_hidden_topics_sql
      return "" if !SiteSetting.shadowban_enabled

      <<~SQL
        \sAND NOT EXISTS (
          SELECT 1
          FROM shadowban_posts marks
          WHERE marks.hidden_topic_id = topics.id
            AND marks.user_id <> u.id
            #{"AND NOT (u.admin OR u.moderator)" if SiteSetting.shadowban_show_to_staff}
        )
      SQL
    end
  end

  module PostExtension
    attr_accessor :shadowban_silent, :shadowban_dropped_like

    def publish_message!(channel, message, opts = {})
      return if shadowban_silent
      return super if topic.blank? || !DiscourseShadowban.marked?(self)

      user_ids = [user_id]
      user_ids |= User.human_users.staff.pluck(:id) if SiteSetting.shadowban_show_to_staff
      user_ids &= topic.secure_audience_publish_messages[:user_ids] if topic.private_message?

      MessageBus.publish(channel, message, opts.merge(user_ids: user_ids)) if user_ids.present?
    end

    private

    # super only returns a value when it counted the reply
    def create_reply_relationship_with(post)
      counted = super
      if counted && DiscourseShadowban.uncounted?(self)
        Post.where(id: post.id).update_all("reply_count = reply_count - 1")
      end
      counted
    end
  end

  module PostClassExtension
    def for_mailing_list(user, since)
      DiscourseShadowban.filter_posts(super, user)
    end
  end

  module TopicClassExtension
    def for_digest(user, since, opts = nil)
      DiscourseShadowban.filter_topics(super, user)
    end

    def similar_to(title, raw, user = nil)
      return super if DiscourseShadowban.sees_everything?(user)
      topics = super.to_a
      marks = DiscourseShadowban.marks_hidden_from(user)
      hidden = marks.where(hidden_topic_id: topics.map(&:id)).pluck(:hidden_topic_id)
      topics.reject { |topic| hidden.include?(topic.id) }
    end

    # Shown on the 404 page, which is cached for everybody
    def recent(max = 10)
      DiscourseShadowban.filter_topics(super, nil)
    end

    # These two feed reset_highest and reset_all_highest!, which recount topics
    # when a post is deleted and in a scheduled job
    def public_post_types_sql
      "#{super}#{shadowban_uncounted_sql}"
    end

    def staff_post_types_sql
      SiteSetting.shadowban_show_to_staff ? super : "#{super}#{shadowban_uncounted_sql}"
    end

    private

    def shadowban_uncounted_sql
      return "" if !SiteSetting.shadowban_enabled

      <<~SQL
        \sAND (
          posts.id NOT IN (SELECT post_id FROM shadowban_posts) OR
          posts.topic_id IN (
            SELECT hidden_topic_id FROM shadowban_posts WHERE hidden_topic_id IS NOT NULL
          )
        )
      SQL
    end
  end

  module PostCreatorClassExtension
    # Picking the post number is what raises the topic's post count and marks it
    # as unread. Core skips that for the post types used here.
    def before_create_tasks(post)
      if post.post_number.nil? && shadowban_uncounted?(post)
        type = SiteSetting.shadowban_show_to_staff ? :whisper : :small_action
        post.post_number = Topic.next_post_number(post.topic_id, post_type: Post.types[type])
      end
      super
    end

    private

    # Without a post number yet, the only sign of a first post is an empty topic
    def shadowban_uncounted?(post)
      DiscourseShadowban.marked?(post) && !DiscourseShadowban.hidden_topic?(post.topic) &&
        Post.with_deleted.exists?(topic_id: post.topic_id)
    end
  end

  module PostCreatorExtension
    private

    def update_topic_stats
      super if !DiscourseShadowban.uncounted?(@post)
    end

    def update_user_counts
      super if !DiscourseShadowban.marked?(@post)
    end
  end

  # Likes and reactions given during a shadowban are never stored. The browser shows them until
  # the page is loaded again. Removing one from before the shadowban works as usual.
  module PostActionCreatorExtension
    def perform
      return super if @post_action_name != :like
      return super if !DiscourseShadowban.drops_reactions?(@created_by, @post) || !post_can_act?

      @post.shadowban_dropped_like = true
      result = PostActionCreator::CreateResult.new
      result.success = true
      result.post_action =
        PostAction.new(user: @created_by, post: @post, post_action_type_id: @post_action_type_id)
      result
    end
  end

  module PostActionDestroyerExtension
    def perform
      like = { user: @destroyed_by, post_action_type_id: PostActionType::LIKE_POST_ACTION_ID }
      return super if @post_action_type_id != like[:post_action_type_id]
      return super if !DiscourseShadowban.drops_reactions?(@destroyed_by, @post)
      return super if PostAction.exists?(post: @post, **like)

      result = PostActionDestroyer::DestroyResult.new
      result.success = true
      result.post = @post
      result
    end
  end

  # The browser takes over the answer to a like, so it has to include the dropped one
  module PostSerializerExtension
    def actions_summary
      return super if !object.shadowban_dropped_like

      like = { id: PostActionType::LIKE_POST_ACTION_ID }
      others = super.reject { |action| like.merge!(action) if action[:id] == like[:id] }
      [
        { **like.except(:can_act), count: like[:count].to_i + 1, acted: true, can_undo: true },
        *others,
      ]
    end
  end

  # From the bundled discourse-reactions plugin
  module ReactionManagerExtension
    def toggle!
      return super if reaction_value == previous_reaction_value
      return super if !DiscourseShadowban.drops_reactions?(@user, @post)
      return super if !@user.guardian.can_use_reactions?(@post)

      # The callers tell everybody's browser about the reaction through this post
      @post.shadowban_silent = true
    end
  end
end
