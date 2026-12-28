# frozen_string_literal: true

module ::DiscourseShadowban
  module TopicViewExtension
    private

    def filter_post_types(posts)
      DiscourseShadowban.filter(super, "posts.user_id", @user)
    end
  end

  module TopicQueryExtension
    # Also used without going through create_list, e.g. for category topics
    def default_results(options = {})
      DiscourseShadowban.filter(super, "topics.user_id", @user)
    end
  end

  # The nested view doesn't use TopicView to load posts. Its queries either go
  # through apply_visibility, or are raw SQL finding ids for load_posts_for_tree.
  module TreeLoaderExtension
    def apply_visibility(scope, **options)
      table = options.fetch(:posts_table, "posts")
      DiscourseShadowban.filter(super, "#{table}.user_id", guardian.user)
    end

    def load_posts_for_tree(scope)
      DiscourseShadowban.filter(super, "posts.user_id", guardian.user)
    end

    def direct_reply_counts(post_numbers)
      counts = super
      ids = DiscourseShadowban.hidden_ids(guardian.user)
      return counts if ids.empty? || counts.empty?

      hidden =
        Post
          .with_deleted
          .where(topic_id: topic.id, reply_to_post_number: counts.keys, user_id: ids)
          .where(post_type: visible_post_types)
          .group(:reply_to_post_number)
          .count
      counts.to_h { |number, count| [number, count - hidden.fetch(number, 0)] }
    end
  end

  # Staff keep access through direct links whatever shadowban_show_to_staff says,
  # because reviewing flags and deleting posts depend on these checks.
  module GuardianExtension
    def can_see_post?(post)
      super && (is_staff? || !DiscourseShadowban.hidden_from?(post.user, user))
    end

    # A topic by a banned user stays reachable if other people took part in it
    def can_see_topic?(topic, hide_deleted = true)
      return false unless super
      return true if is_staff? || !DiscourseShadowban.hidden_from?(topic.user, user)

      DiscourseShadowban
        .filter(Post.where(topic_id: topic.id), "posts.user_id", user)
        .where(post_type: Post.types[:regular])
        .exists?
    end
  end

  module GuardianScopeExtension
    def filter_visible_posts(scope, **)
      posts = super
      is_staff? ? posts : DiscourseShadowban.filter(posts, "posts.user_id", user)
    end

    def filter_visible_posts_without_topic_check(scope)
      posts = super
      is_staff? ? posts : DiscourseShadowban.filter(posts, "posts.user_id", user)
    end
  end

  module SearchExtension
    private

    def posts_query(...)
      DiscourseShadowban.filter(super, "posts.user_id", @guardian.user)
    end
  end

  module PostsControllerExtension
    # /posts.json and /posts.rss
    def latest
      DiscourseShadowban.filter(Post.all, "posts.user_id", current_user).scoping { super }
    end
  end

  module UserSummaryExtension
    def topics
      shadowban_filter(super)
    end

    def replies
      shadowban_filter(super)
    end

    def links
      shadowban_filter(super)
    end

    private

    def shadowban_filter(relation)
      DiscourseShadowban.hidden_from?(@user, @guardian&.user) ? relation.none : relation
    end
  end

  module UserActionExtension
    def apply_common_filters(builder, user_id, guardian, ignore_private_messages = false)
      super
      ids = DiscourseShadowban.hidden_ids(guardian.user)
      if ids.present?
        builder.where(
          "COALESCE(p.user_id, t.user_id) IS NULL OR COALESCE(p.user_id, t.user_id) NOT IN (:shadowbanned_ids)",
          shadowbanned_ids: ids,
        )
      end
    end
  end

  module PostAlerterExtension
    def create_notification(user, type, post, opts = {})
      super if !DiscourseShadowban.hidden_from?(post&.user, user)
    end
  end

  module PostJobsEnqueuerExtension
    private

    # Updates the new/unread counters of open browsers and sends the post to
    # users in mailing list mode
    def after_post_create
      super if !DiscourseShadowban.banned?(@post.user)
    end

    def after_topic_create
      super if !DiscourseShadowban.banned?(@post.user)
    end
  end

  module PostExtension
    def publish_message!(channel, message, opts = {})
      return super if topic.blank? || !DiscourseShadowban.banned?(user)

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
      DiscourseShadowban.filter(super, "posts.user_id", user)
    end
  end

  module TopicClassExtension
    def for_digest(user, since, opts = nil)
      DiscourseShadowban.filter(super, "topics.user_id", user)
    end

    def similar_to(title, raw, user = nil)
      ids = DiscourseShadowban.hidden_ids(user)
      ids.empty? ? super : super.to_a.reject { |topic| ids.include?(topic.user_id) }
    end

    # Shown on the 404 page, which is cached for everybody
    def recent(max = 10)
      DiscourseShadowban.filter(super, "topics.user_id", nil)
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
      ids = DiscourseShadowban.banned_ids
      return "" if ids.empty?

      <<~SQL
        \sAND (
          posts.user_id IS NULL OR
          posts.user_id NOT IN (#{ids.map(&:to_i).join(",")}) OR
          posts.user_id = (SELECT t.user_id FROM topics t WHERE t.id = posts.topic_id)
        )
      SQL
    end
  end

  module PostCreatorClassExtension
    # Picking the post number is what raises the topic's post count and marks it
    # as unread. Core skips that for the post types used here.
    def before_create_tasks(post)
      if post.post_number.nil? && DiscourseShadowban.uncounted?(post)
        type = SiteSetting.shadowban_show_to_staff ? :whisper : :small_action
        post.post_number = Topic.next_post_number(post.topic_id, post_type: Post.types[type])
      end
      super
    end
  end

  module PostCreatorExtension
    private

    def update_topic_stats
      super if !DiscourseShadowban.uncounted?(@post)
    end

    def update_user_counts
      super if !DiscourseShadowban.banned?(@post.user)
    end
  end
end
