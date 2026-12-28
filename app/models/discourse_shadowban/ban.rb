# frozen_string_literal: true

module ::DiscourseShadowban
  class Ban < ActiveRecord::Base
    self.table_name = "shadowban_bans"

    belongs_to :user
    belongs_to :created_by, class_name: "User"
    belongs_to :lifted_by, class_name: "User", optional: true

    validates :reason, presence: true
    validates :ends_at, presence: true

    scope :active, -> { where(lifted_at: nil).where("shadowban_bans.ends_at > ?", Time.zone.now) }
  end
end
