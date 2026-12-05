class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :password_digest, null: false
      t.string :timezone, null: false
      t.integer :rollover_hour, null: false, default: 5
      t.text :ai_provider
      t.text :ai_model
      t.text :ai_api_key
      t.timestamps

      t.check_constraint "id = 1", name: "only_one_owner"
      t.check_constraint "rollover_hour BETWEEN 0 AND 23", name: "valid_rollover_hour"
    end
  end
end
