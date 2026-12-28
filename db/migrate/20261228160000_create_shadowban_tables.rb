# frozen_string_literal: true

class CreateShadowbanTables < ActiveRecord::Migration[7.2]
  def change
    create_table :shadowban_bans do |t|
      t.bigint :user_id, null: false
      t.bigint :created_by_id, null: false
      t.text :reason, null: false
      t.datetime :ends_at, null: false
      t.datetime :lifted_at
      t.bigint :lifted_by_id
      t.timestamps
    end
    add_index :shadowban_bans, %i[user_id ends_at]

    # hidden_topic_id is only set for the first post of a topic
    create_table :shadowban_posts, id: false do |t|
      t.bigint :post_id, null: false, primary_key: true
      t.bigint :user_id, null: false
      t.bigint :hidden_topic_id
    end
    add_index :shadowban_posts, :hidden_topic_id, unique: true, where: "hidden_topic_id IS NOT NULL"
  end
end
