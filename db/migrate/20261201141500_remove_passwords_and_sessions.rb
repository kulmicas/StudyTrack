class RemovePasswordsAndSessions < ActiveRecord::Migration[8.1]
  def up
    drop_table :sessions
    remove_column :users, :password_digest, :string
  end

  def down
    add_column :users, :password_digest, :string, null: false, default: ""
    create_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
  end
end
