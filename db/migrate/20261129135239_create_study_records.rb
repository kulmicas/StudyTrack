class CreateStudyRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :courses do |t|
      t.string :name, null: false
      t.string :color, null: false
      t.datetime :archived_at
      t.timestamps
    end

    create_table :study_sessions do |t|
      t.references :course, null: false, foreign_key: true
      t.datetime :started_at, null: false
      t.datetime :ended_at
      t.text :note
      t.string :source, null: false
      t.timestamps

      t.index :started_at
      t.index :source, unique: true, where: "ended_at IS NULL", name: "one_running_study_session"
      t.check_constraint "ended_at IS NULL OR ended_at > started_at", name: "positive_session_duration"
      t.check_constraint "source IN ('timer', 'manual')", name: "valid_session_source"
      t.check_constraint "ended_at IS NOT NULL OR source = 'timer'", name: "only_timers_can_run"
    end

    create_table :allocations do |t|
      t.references :course, null: false, foreign_key: true
      t.date :study_date, null: false
      t.integer :minutes, null: false
      t.text :nudge
      t.timestamps

      t.index [ :study_date, :course_id ], unique: true
      t.check_constraint "typeof(minutes) = 'integer' AND minutes BETWEEN 0 AND 1440", name: "valid_allocation_minutes"
    end

    create_table :events do |t|
      t.string :actor, null: false
      t.string :op, null: false
      t.string :entity_type, null: false
      t.integer :entity_id, null: false
      t.json :before
      t.json :after
      t.datetime :created_at, null: false

      t.index [ :entity_type, :entity_id ]
    end
  end
end
