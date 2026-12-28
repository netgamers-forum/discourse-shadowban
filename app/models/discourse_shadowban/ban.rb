# frozen_string_literal: true

module ::DiscourseShadowban
  class Ban < ActiveRecord::Base
    self.table_name = "shadowban_bans"

    # Users who should stay away for longer should be suspended, and told so
    MAX_DURATION = 1.month
    MAX_REASON_LENGTH = 1000

    belongs_to :user
    belongs_to :created_by, class_name: "User"
    belongs_to :lifted_by, class_name: "User", optional: true

    validates :reason, presence: true, length: { maximum: MAX_REASON_LENGTH }
    validates :ends_at, presence: true
    validate :ends_within_limits, on: :create
    validate :only_one_active, on: :create

    scope :active, -> { where(lifted_at: nil).where("shadowban_bans.ends_at > ?", Time.zone.now) }

    def lift!(by)
      update!(lifted_at: Time.zone.now, lifted_by: by)
    end

    private

    def ends_within_limits
      return if ends_at.blank?
      if ends_at.past?
        errors.add(:ends_at, I18n.t("shadowban.errors.ends_in_the_past"))
      elsif ends_at > MAX_DURATION.from_now + 1.hour
        # The extra hour allows for a wrong clock in the browser
        errors.add(:ends_at, I18n.t("shadowban.errors.too_long"))
      end
    end

    def only_one_active
      return if user_id.blank?
      errors.add(:base, I18n.t("shadowban.errors.already_active")) if Ban.active.exists?(user_id:)
    end
  end
end
