class SupportMultipleAgentConversations < ActiveRecord::Migration[8.1]
  def up
    remove_index :agent_conversations, :user_id
    add_column :agent_conversations, :kind, :string, null: false, default: "chat"
    add_column :agent_conversations, :title, :string
    add_column :agent_conversations, :context_key, :string
    add_index :agent_conversations, %i[user_id updated_at]
    add_index :agent_conversations, %i[user_id context_key], unique: true, where: "context_key IS NOT NULL"
  end

  def down
    remove_index :agent_conversations, %i[user_id context_key]
    remove_index :agent_conversations, %i[user_id updated_at]
    remove_column :agent_conversations, :context_key
    remove_column :agent_conversations, :title
    remove_column :agent_conversations, :kind
    add_index :agent_conversations, :user_id, unique: true
  end
end
