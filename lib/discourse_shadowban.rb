# frozen_string_literal: true

module ::DiscourseShadowban
  PLUGIN_NAME = "discourse-shadowban"

  def self.banned?(user)
    SiteSetting.shadowban_enabled && user.present? && Ban.active.exists?(user_id: user.id)
  end

  # Whether a staff member can start and lift shadowbans
  def self.available_to?(staff)
    return false if !SiteSetting.shadowban_enabled || staff.blank?
    staff.admin? || (staff.moderator? && SiteSetting.shadowban_allow_moderators)
  end

  # What staff see on the user's admin page
  def self.ban_info(user)
    ban = Ban.active.includes(:created_by).find_by(user_id: user.id)
    return if ban.blank?

    {
      ends_at: ban.ends_at,
      reason: ban.reason,
      created_by: BasicUserSerializer.new(ban.created_by, root: false).as_json,
    }
  end

  # Nil if users don't get a message
  def self.message_delay_days
    return if !SiteSetting.shadowban_enabled || !SiteSetting.shadowban_send_message
    SiteSetting.shadowban_message_delay_days
  end

  # Whether a post is about to be, or has been, marked as shadowbanned
  def self.marked?(post)
    return false if !SiteSetting.shadowban_enabled || post.blank?
    post.new_record? ? should_mark?(post) : MarkedPost.exists?(post_id: post.id)
  end

  def self.should_mark?(post)
    post.post_type == Post.types[:regular] && post.topic.present? && banned?(post.user) &&
      !only_to_staff?(post)
  end

  # Whether a user's likes and reactions to a post are ignored
  def self.drops_reactions?(user, post)
    post&.topic.present? && banned?(user) && !only_to_staff?(post, from: user.id)
  end

  # Private messages between the user and staff are never shadowbanned
  def self.only_to_staff?(post, from: post.user_id)
    return false if !post.topic.private_message?

    post
      .topic
      .all_allowed_users
      .human_users
      .where(admin: false, moderator: false)
      .where.not(id: from)
      .none?
  end

  # The marked posts of a topic, also the deleted ones, because staff can see those
  def self.marked_post_ids(topic)
    return Set.new if !SiteSetting.shadowban_enabled
    posts = Post.with_deleted.where(topic_id: topic.id)
    MarkedPost.where(post_id: posts.select(:id)).pluck(:post_id).to_set
  end

  def self.hidden_topic?(topic)
    SiteSetting.shadowban_enabled && MarkedPost.exists?(hidden_topic_id: topic.id)
  end

  # Marked replies must leave no trace in the topic's counters. Marked topics are
  # hidden as a whole, so their counters can work normally.
  def self.uncounted?(post)
    marked?(post) && !post.is_first_post? && !hidden_topic?(post.topic)
  end

  # The system user is staff too, but core uses it to build content shown to
  # everybody (e.g. the topics featured on the categories page).
  def self.sees_everything?(viewer)
    return true if !SiteSetting.shadowban_enabled
    SiteSetting.shadowban_show_to_staff && viewer.present? && viewer.human? && viewer.staff?
  end

  def self.hidden_from?(post, viewer)
    marked?(post) && post.user_id != viewer&.id && !sees_everything?(viewer)
  end

  def self.marks_hidden_from(viewer)
    MarkedPost.where.not(user_id: viewer&.id || 0)
  end

  # For posts of many topics, like search results: also leaves out everything in
  # hidden topics.
  def self.filter_posts(scope, viewer, id: "posts.id", topic_id: "posts.topic_id")
    return scope if sees_everything?(viewer)
    marks = marks_hidden_from(viewer)
    scope.where("#{id} NOT IN (?)", marks.select(:post_id)).where(
      "#{topic_id} NOT IN (?)",
      marks.hidden_topics.select(:hidden_topic_id),
    )
  end

  # For the posts of a topic somebody is reading. Opening a hidden topic also shows
  # its author's posts. `reveal` is the number of a marked post to show anyway.
  def self.filter_posts_in(topic, scope, viewer, table: "posts", reveal: nil)
    return scope if sees_everything?(viewer)
    marks = marks_hidden_from(viewer)
    marks = marks.where.not(user_id: topic.user_id) if topic.user_id && hidden_topic?(topic)
    scope.where(
      "#{table}.id NOT IN (:marked) OR #{table}.post_number = :reveal",
      marked: marks.select(:post_id),
      reveal: reveal || 0,
    )
  end

  # The number of the post a link points to, or nil if the link may come from
  # Discourse itself. Topic lists link to the post after the last one read, which
  # can be a marked post if there are newer posts after it.
  def self.linked_post_number(topic, post_number, viewer)
    return if post_number.to_i <= 1
    if viewer && post_number < topic.highest_post_number
      last_read =
        TopicUser.where(topic_id: topic.id, user_id: viewer.id).pick(:last_read_post_number)
      return if last_read == post_number - 1
    end
    post_number
  end

  def self.filter_topics(scope, viewer)
    return scope if sees_everything?(viewer)
    hidden = marks_hidden_from(viewer).hidden_topics.select(:hidden_topic_id)
    scope.where("topics.id NOT IN (?)", hidden)
  end
end
