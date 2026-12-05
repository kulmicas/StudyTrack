class CreateCheckIns < ActiveRecord::Migration[8.1]
  def change
    create_table :check_ins do |t|
      t.date :study_date, null: false, index: { unique: true }
      t.integer :my_rating
      t.text :my_words
      t.string :plan_review
      t.string :tomorrow_load
      t.text :agent_summary_md
      t.integer :agent_rating
      t.json :plan_snapshot
      t.string :created_by, null: false
      t.timestamps

      t.check_constraint "my_rating IS NULL OR my_rating BETWEEN 1 AND 10", name: "valid_my_rating"
      t.check_constraint "agent_rating IS NULL OR agent_rating BETWEEN 1 AND 10", name: "valid_agent_rating"
      t.check_constraint "plan_review IS NULL OR plan_review IN ('spot_on', 'too_much', 'too_little', 'wrong_focus')",
        name: "valid_plan_review"
      t.check_constraint "tomorrow_load IS NULL OR tomorrow_load IN ('light', 'regular', 'long')", name: "valid_tomorrow_load"
    end
  end
end
