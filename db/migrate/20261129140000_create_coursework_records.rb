class CreateCourseworkRecords < ActiveRecord::Migration[8.1]
  BACKFILL_LOOSE_LISTS = <<~SQL.squish
    INSERT INTO lists (course_id, name, display, position, created_at, updated_at)
    SELECT courses.id, 'Loose', 'checklist', 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
    FROM courses
    WHERE NOT EXISTS (
      SELECT 1 FROM lists WHERE lists.course_id = courses.id AND lists.name = 'Loose'
    )
  SQL

  def change
    add_column :courses, :brief_md, :text, null: false, default: ""

    create_table :lists do |t|
      t.references :course, null: false, foreign_key: true
      t.string :name, null: false
      t.string :done_means
      t.string :display, null: false, default: "checklist"
      t.date :target_on
      t.integer :position, null: false, default: 0
      t.datetime :archived_at
      t.timestamps

      t.index [ :course_id, :position ]
      t.check_constraint "display IN ('grid', 'checklist', 'counter', 'slider', 'stages')", name: "valid_list_display"
      t.check_constraint "typeof(position) = 'integer' AND position >= 0", name: "valid_list_position"
    end

    reversible do |direction|
      direction.up { execute BACKFILL_LOOSE_LISTS }
    end

    create_table :commitments do |t|
      t.references :course, null: false, foreign_key: true
      t.string :title, null: false
      t.date :due_on, null: false
      t.string :due_time
      t.string :outcome
      t.text :note
      t.timestamps

      t.index [ :course_id, :due_on ]
      t.check_constraint "due_time IS NULL OR (length(due_time) = 5 AND due_time GLOB '[0-2][0-9]:[0-5][0-9]' AND substr(due_time, 1, 2) BETWEEN '00' AND '23')", name: "valid_commitment_due_time"
      t.check_constraint "outcome IS NULL OR outcome IN ('met', 'missed', 'dropped')", name: "valid_commitment_outcome"
    end

    create_table :items do |t|
      t.references :list, null: false, foreign_key: true
      t.references :commitment, foreign_key: true
      t.integer :position, null: false, default: 0
      t.string :label, null: false
      t.string :title
      t.string :group_label
      t.date :due_on
      t.date :planned_on
      t.date :done_on
      t.text :note
      t.datetime :archived_at
      t.timestamps

      t.index [ :list_id, :label ], unique: true
      t.index [ :list_id, :position ]
      t.index :planned_on
      t.index :done_on
      t.check_constraint "typeof(position) = 'integer' AND position >= 0", name: "valid_item_position"
    end

    create_table :progress_marks do |t|
      t.references :item, null: false, foreign_key: true
      t.date :on, null: false
      t.integer :percent, null: false
      t.string :actor, null: false
      t.timestamps

      t.index [ :item_id, :on ]
      t.check_constraint "typeof(percent) = 'integer' AND percent BETWEEN 0 AND 100", name: "valid_progress_percent"
    end
  end
end
