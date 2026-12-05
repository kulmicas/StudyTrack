class AddAiReplanModelToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :ai_replan_model, :text
  end
end
