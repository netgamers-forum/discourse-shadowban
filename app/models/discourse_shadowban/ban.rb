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

    # Waits for the user's latest shadowban, so that the message about one does not give another away
    scope :message_due,
          ->(ended_before) do
            where(send_message: true, message_sent_at: nil).where(<<~SQL, ended_before:)
              NOT EXISTS (
                SELECT 1
                FROM shadowban_bans latest
                WHERE latest.user_id = shadowban_bans.user_id
                  AND COALESCE(latest.lifted_at, latest.ends_at) > :ended_before
              )
            SQL
          end

    def ended_at
      lifted_at || ends_at
    end

    def lift!(by)
      update!(lifted_at: Time.zone.now, lifted_by: by)
    end

    def send_message!
      # Set first: no message is better than the same one every day
      update_columns(message_sent_at: Time.zone.now)
      SystemMessage.create_from_system_user(user, :shadowban_ended, message_params)
    rescue StandardError
      update_columns(message_sent_at: nil)
      raise
    end

    private

    def message_params
      I18n.with_locale(user.effective_locale) do
        {
          duration: I18n.t("shadowban.duration", count: ((ended_at - created_at) / 1.day).ceil),
          start_date: I18n.l(created_at, format: :date_only),
          end_date: I18n.l(ended_at, format: :date_only),
          reason: reason.gsub(/^/, "> "),
        }
      end
    end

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
