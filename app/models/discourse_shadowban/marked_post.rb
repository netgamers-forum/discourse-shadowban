# frozen_string_literal: true

module ::DiscourseShadowban
  # A post written during a shadowban. It stays hidden after the shadowban ends.
  class MarkedPost < ActiveRecord::Base
    self.table_name = "shadowban_posts"
    self.primary_key = "post_id"

    belongs_to :post

    scope :hidden_topics, -> { where.not(hidden_topic_id: nil) }

    def self.mark!(post)
      insert(
        {
          post_id: post.id,
          user_id: post.user_id,
          hidden_topic_id: post.is_first_post? ? post.topic_id : nil,
        },
      )
    end
  end
end
