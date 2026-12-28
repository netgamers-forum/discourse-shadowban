# frozen_string_literal: true

class AddMessageToShadowbanBans < ActiveRecord::Migration[7.2]
  def change
    # Whether staff were told that the user will get to read the reason
    add_column :shadowban_bans, :send_message, :boolean, null: false, default: false
    add_column :shadowban_bans, :message_sent_at, :datetime
  end
end
