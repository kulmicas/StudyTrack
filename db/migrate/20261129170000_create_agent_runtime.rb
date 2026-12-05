class CreateAgentRuntime < ActiveRecord::Migration[8.1]
  def change
    create_table :agent_conversations do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.timestamps
    end

    create_table :agent_turns do |t|
      t.references :agent_conversation, null: false, foreign_key: true
      t.text :message, null: false
      t.text :reply, null: false, default: ""
      t.string :status, null: false, default: "queued"
      t.string :failure
      t.string :provider
      t.string :model
      t.json :view_context, null: false, default: {}
      t.datetime :started_at
      t.timestamps
      t.index :agent_conversation_id, unique: true, where: "status IN ('queued', 'running')",
        name: "one_active_agent_turn"
    end

    create_table :agent_confirmations do |t|
      t.references :agent_turn, null: false, foreign_key: true
      t.string :action, null: false
      t.json :arguments, null: false
      t.json :before, null: false
      t.string :status, null: false, default: "pending"
      t.timestamps
    end

    add_reference :events, :agent_turn, foreign_key: true
    add_reference :events, :reverts_event, foreign_key: { to_table: :events }, index: { unique: true }
  end
end
