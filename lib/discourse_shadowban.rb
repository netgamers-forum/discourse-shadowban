# frozen_string_literal: true

module ::DiscourseShadowban
  PLUGIN_NAME = "discourse-shadowban"

  def self.usernames
    return [] unless SiteSetting.shadowban_enabled
    SiteSetting
      .shadowban_users
      .split("|")
      .map { |u| User.normalize_username(u.strip) }
      .compact_blank
  end

  def self.banned?(user)
    user.present? && usernames.include?(user.username_lower)
  end

  def self.banned_ids
    names = usernames
    names.empty? ? [] : User.where(username_lower: names).pluck(:id)
  end

  # The system user is staff too, but core uses it to build content shown to
  # everybody (e.g. the topics featured on the categories page).
  def self.exempt_staff?(viewer)
    SiteSetting.shadowban_show_to_staff && viewer.present? && viewer.human? && viewer.staff?
  end

  def self.hidden_from?(author, viewer)
    banned?(author) && author.id != viewer&.id && !exempt_staff?(viewer)
  end

  def self.hidden_ids(viewer)
    exempt_staff?(viewer) ? [] : banned_ids - [viewer&.id]
  end

  # Rows without a user (deleted accounts) have to be kept explicitly, because
  # `NULL NOT IN (...)` is not true in SQL.
  def self.filter(scope, column, viewer)
    ids = hidden_ids(viewer)
    ids.empty? ? scope : scope.where("#{column} IS NULL OR #{column} NOT IN (?)", ids)
  end

  # Topics started by a banned user are already hidden from everybody else, so
  # their counters can work normally. Elsewhere the post must leave no trace.
  def self.uncounted?(post)
    banned?(post.user) && post.topic.present? && post.topic.user_id != post.user_id
  end
end
