# frozen_string_literal: true

module ::DiscourseShadowban
  PLUGIN_NAME = "discourse-shadowban"

  def self.banned?(user)
    SiteSetting.shadowban_enabled && user.present? && Ban.active.exists?(user_id: user.id)
  end

  # Whether a post is about to be, or has been, marked as shadowbanned
  def self.marked?(post)
    return false if !SiteSetting.shadowban_enabled || post.blank?
    post.new_record? ? should_mark?(post) : MarkedPost.exists?(post_id: post.id)
  end

  def self.should_mark?(post)
    post.post_type == Post.types[:regular] && post.topic.present? && banned?(post.user)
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

  # For the posts of a topic somebody is reading
  def self.filter_posts_in(topic, scope, viewer, table: "posts")
    return scope if sees_everything?(viewer)
    marks = marks_hidden_from(viewer)
    marks = marks.where.not(user_id: topic.user_id) if topic.user_id && hidden_topic?(topic)
    scope.where("#{table}.id NOT IN (?)", marks.select(:post_id))
  end

  def self.filter_topics(scope, viewer)
    return scope if sees_everything?(viewer)
    hidden = marks_hidden_from(viewer).hidden_topics.select(:hidden_topic_id)
    scope.where("topics.id NOT IN (?)", hidden)
  end
end
