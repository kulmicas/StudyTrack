class CreateIntegrationTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :integration_tokens do |t|
      t.string :name, null: false
      t.string :token_digest, null: false
      t.json :scopes, null: false
      t.timestamps
    end

    add_index :integration_tokens, :name, unique: true
    add_index :integration_tokens, :token_digest, unique: true
  end
end
