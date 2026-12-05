class AddStudyPreferencesAndTour < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :tour_dismissed_at, :datetime

    create_table :study_preferences do |t|
      t.string :label, null: false
      t.datetime :archived_at
      t.timestamps
    end

    add_index :study_preferences, :archived_at
  end
end
