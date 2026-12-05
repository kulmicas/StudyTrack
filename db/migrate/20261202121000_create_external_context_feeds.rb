class CreateExternalContextFeeds < ActiveRecord::Migration[8.1]
  def change
    create_table :external_context_feeds do |t|
      t.string :actor, null: false
      t.string :name, null: false
      t.text :content, null: false
      t.datetime :expires_at, null: false
      t.timestamps

      t.index [ :actor, :name ], unique: true
      t.index :expires_at
    end
  end
end
