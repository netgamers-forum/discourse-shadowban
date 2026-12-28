# frozen_string_literal: true

module Jobs
  class SendShadowbanMessages < ::Jobs::Scheduled
    every 1.day

    def execute(args)
      return if DiscourseShadowban.message_delay_days.nil?

      DiscourseShadowban::Ban
        .message_due(DiscourseShadowban.message_delay_days.days.ago)
        .includes(:user)
        .find_each do |ban|
          ban.send_message!
        rescue => e
          # Tried again on the next run
          Discourse.warn_exception(e, message: "Could not send the message for shadowban #{ban.id}")
        end
    end
  end
end
