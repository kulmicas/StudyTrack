class AddAgentIntegrationSupport < ActiveRecord::Migration[8.1]
  def change
    add_column :integration_tokens, :last_used_at, :datetime

    # Replays for integration writes sent with an Idempotency-Key. The response is stored in the same
    # transaction as the write, so a retried request after a timeout returns the original result.
    create_table :api_idempotency_keys do |t|
      t.string :actor, null: false
      t.string :key, null: false
      t.string :request_digest, null: false
      t.integer :status, null: false
      t.json :body, null: false
      t.datetime :created_at, null: false
    end
    add_index :api_idempotency_keys, %i[actor key], unique: true
    add_index :api_idempotency_keys, :created_at
  end
end
