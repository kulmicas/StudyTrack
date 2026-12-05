class HardenDailyLoop < ActiveRecord::Migration[8.1]
  def up
    create_table :day_plans do |t|
      t.date :study_date, null: false, index: { unique: true }
      t.integer :revision, null: false, default: 0
      t.json :baseline
      t.boolean :rest, null: false, default: false
      t.timestamps
    end

    add_column :events, :operation_id, :string
    add_column :events, :operation_data, :json
    add_index :events, :operation_id
    add_index :events, :operation_id, unique: true, where: "entity_type = 'DayPlan'", name: "index_events_on_plan_operation"

    add_column :items, :source, :string, null: false, default: "legacy"
    add_column :items, :source_ref, :string
    add_column :items, :completion_via_commitment, :boolean, null: false, default: false
    add_column :commitments, :due_timezone, :string
    add_column :commitments, :resolved_at, :datetime
    add_column :commitments, :kind, :string, null: false, default: "task"

    create_table :commitment_evidences do |t|
      t.references :commitment, null: false, foreign_key: true
      t.references :item, foreign_key: true
      t.references :submission, foreign_key: { to_table: :commitments }
      t.index [ :commitment_id, :item_id ], unique: true
      t.index [ :commitment_id, :submission_id ], unique: true
      t.check_constraint "(item_id IS NULL) != (submission_id IS NULL)", name: "one_evidence_source"
      t.timestamps
    end

    add_column :check_ins, :notes_for_tomorrow, :text
    remove_check_constraint :check_ins, name: "valid_tomorrow_load"
    remove_check_constraint :check_ins, name: "valid_my_rating"
    # Adjacent grades collapse into one band: 1–2 → 1, ..., 9–10 → 5.
    execute "UPDATE check_ins SET my_rating = (my_rating + 1) / 2"
    execute "UPDATE check_ins SET tomorrow_load = CASE tomorrow_load WHEN 'regular' THEN 'medium' WHEN 'long' THEN 'hard' ELSE tomorrow_load END"
    add_check_constraint :check_ins, "my_rating IS NULL OR my_rating BETWEEN 1 AND 5", name: "valid_my_rating"
    add_check_constraint :check_ins, "tomorrow_load IS NULL OR tomorrow_load IN ('light', 'medium', 'hard')", name: "valid_tomorrow_load"
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Original check-in grades cannot be recovered from five bands."
  end
end
