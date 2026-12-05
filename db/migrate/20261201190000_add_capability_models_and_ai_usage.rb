class AddCapabilityModelsAndAiUsage < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :ai_setup_model, :text

    create_table :ai_usages do |t|
      t.string :provider, null: false
      t.string :model, null: false
      t.string :kind, null: false
      t.integer :input_tokens, null: false, default: 0
      t.integer :output_tokens, null: false, default: 0
      t.integer :cache_read_tokens, null: false, default: 0
      t.integer :cache_write_tokens, null: false, default: 0
      t.decimal :cost_usd, precision: 12, scale: 6
      t.datetime :created_at, null: false
      t.index :created_at
    end
  end
end
