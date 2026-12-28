# frozen_string_literal: true

module ::DiscourseShadowban
  class BansController < ::ApplicationController
    requires_plugin PLUGIN_NAME

    before_action :ensure_staff
    before_action :find_user

    def create
      ban =
        Ban.new(
          user: @user,
          created_by: current_user,
          reason: params[:reason].to_s.strip,
          ends_at: parse_time(params[:ends_at]),
          # Not if the dialog said that the reason stays private, even if the setting changed since
          send_message:
            params[:send_message] == "true" && DiscourseShadowban.message_delay_days.present?,
        )

      # The lock keeps two staff members from starting a shadowban at the same time
      saved = @user.with_lock { ban.save }
      return render_json_error(ban) if !saved

      log("shadowban_user", ends_at: ban.ends_at.iso8601, reason: ban.reason)
      render_ban
    end

    def destroy
      ban = Ban.active.find_by(user_id: @user.id)
      raise Discourse::NotFound if ban.blank?

      ban.lift!(current_user)
      log("shadowban_lift", ended_early_from: ban.ends_at.iso8601)
      render_ban
    end

    private

    def find_user
      @user = User.find_by(id: params[:user_id])
      raise Discourse::NotFound if @user.blank?
      guardian.ensure_can_shadowban!(@user)
    end

    def parse_time(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError
      nil
    end

    def render_ban
      render json: success_json.merge(shadowban: DiscourseShadowban.ban_info(@user))
    end

    def log(action, details)
      StaffActionLogger.new(current_user).log_custom(action, { subject: @user.username, **details })
    end
  end
end
