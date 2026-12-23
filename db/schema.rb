# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_23_120000) do
  create_table "agent_confirmations", force: :cascade do |t|
    t.integer "agent_turn_id", null: false
    t.string "action", null: false
    t.json "arguments", null: false
    t.json "before", null: false
    t.string "status", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_turn_id"], name: "index_agent_confirmations_on_agent_turn_id"
  end

  create_table "agent_conversations", force: :cascade do |t|
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "chat", null: false
    t.string "title"
    t.string "context_key"
    t.index ["user_id", "context_key"], name: "index_agent_conversations_on_user_id_and_context_key", unique: true, where: "context_key IS NOT NULL"
    t.index ["user_id", "updated_at"], name: "index_agent_conversations_on_user_id_and_updated_at"
  end

  create_table "agent_turns", force: :cascade do |t|
    t.integer "agent_conversation_id", null: false
    t.text "message", null: false
    t.text "reply", default: "", null: false
    t.string "status", default: "queued", null: false
    t.string "failure"
    t.string "provider"
    t.string "model"
    t.json "view_context", default: {}, null: false
    t.datetime "started_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_conversation_id"], name: "index_agent_turns_on_agent_conversation_id"
    t.index ["agent_conversation_id"], name: "one_active_agent_turn", unique: true, where: "status IN ('queued', 'running')"
  end

  create_table "ai_usages", force: :cascade do |t|
    t.string "provider", null: false
    t.string "model", null: false
    t.string "kind", null: false
    t.integer "input_tokens", default: 0, null: false
    t.integer "output_tokens", default: 0, null: false
    t.integer "cache_read_tokens", default: 0, null: false
    t.integer "cache_write_tokens", default: 0, null: false
    t.decimal "cost_usd", precision: 12, scale: 6
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_ai_usages_on_created_at"
  end

  create_table "allocations", force: :cascade do |t|
    t.integer "course_id", null: false
    t.date "study_date", null: false
    t.integer "minutes", null: false
    t.text "nudge"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "commitment_id"
    t.boolean "work_decides", default: true, null: false
    t.index ["commitment_id"], name: "index_allocations_on_commitment_id"
    t.index ["course_id"], name: "index_allocations_on_course_id"
    t.index ["study_date", "course_id"], name: "index_allocations_on_study_date_and_course_id", unique: true
    t.check_constraint "typeof(minutes) = 'integer' AND minutes BETWEEN 0 AND 1440", name: "valid_allocation_minutes"
  end

  create_table "api_idempotency_keys", force: :cascade do |t|
    t.string "actor", null: false
    t.string "key", null: false
    t.string "request_digest", null: false
    t.integer "status", null: false
    t.json "body", null: false
    t.datetime "created_at", null: false
    t.index ["actor", "key"], name: "index_api_idempotency_keys_on_actor_and_key", unique: true
    t.index ["created_at"], name: "index_api_idempotency_keys_on_created_at"
  end

  create_table "check_ins", force: :cascade do |t|
    t.date "study_date", null: false
    t.integer "my_rating"
    t.text "my_words"
    t.string "plan_review"
    t.string "tomorrow_load"
    t.text "agent_summary_md"
    t.integer "agent_rating"
    t.json "plan_snapshot"
    t.string "created_by", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "notes_for_tomorrow"
    t.json "obstacles", default: [], null: false
    t.text "tomorrow_constraints"
    t.integer "tomorrow_focus_course_id"
    t.integer "tomorrow_focus_commitment_id"
    t.index ["study_date"], name: "index_check_ins_on_study_date", unique: true
    t.index ["tomorrow_focus_commitment_id"], name: "index_check_ins_on_tomorrow_focus_commitment_id"
    t.index ["tomorrow_focus_course_id"], name: "index_check_ins_on_tomorrow_focus_course_id"
    t.check_constraint "agent_rating IS NULL OR agent_rating BETWEEN 1 AND 10", name: "valid_agent_rating"
    t.check_constraint "my_rating IS NULL OR my_rating BETWEEN 1 AND 5", name: "valid_my_rating"
    t.check_constraint "plan_review IS NULL OR plan_review IN ('spot_on', 'too_much', 'too_little', 'wrong_focus')", name: "valid_plan_review"
    t.check_constraint "tomorrow_load IS NULL OR tomorrow_load IN ('light', 'medium', 'hard')", name: "valid_tomorrow_load"
  end

  create_table "commitment_evidences", force: :cascade do |t|
    t.integer "commitment_id", null: false
    t.integer "item_id"
    t.integer "submission_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["commitment_id", "item_id"], name: "index_commitment_evidences_on_commitment_id_and_item_id", unique: true
    t.index ["commitment_id", "submission_id"], name: "index_commitment_evidences_on_commitment_id_and_submission_id", unique: true
    t.index ["commitment_id"], name: "index_commitment_evidences_on_commitment_id"
    t.index ["item_id"], name: "index_commitment_evidences_on_item_id"
    t.index ["submission_id"], name: "index_commitment_evidences_on_submission_id"
    t.check_constraint "(item_id IS NULL) != (submission_id IS NULL)", name: "one_evidence_source"
  end

  create_table "commitments", force: :cascade do |t|
    t.integer "course_id", null: false
    t.string "title", null: false
    t.date "due_on", null: false
    t.string "due_time"
    t.string "outcome"
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "due_timezone"
    t.datetime "resolved_at"
    t.string "kind", default: "task", null: false
    t.index ["course_id", "due_on"], name: "index_commitments_on_course_id_and_due_on"
    t.index ["course_id"], name: "index_commitments_on_course_id"
    t.check_constraint "due_time IS NULL OR (length(due_time) = 5 AND due_time GLOB '[0-2][0-9]:[0-5][0-9]' AND substr(due_time, 1, 2) BETWEEN '00' AND '23')", name: "valid_commitment_due_time"
    t.check_constraint "outcome IS NULL OR outcome IN ('met', 'missed', 'dropped')", name: "valid_commitment_outcome"
  end

  create_table "courses", force: :cascade do |t|
    t.string "name", null: false
    t.string "color", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "brief_md", default: "", null: false
    t.integer "weekly_minutes"
  end

  create_table "day_plans", force: :cascade do |t|
    t.date "study_date", null: false
    t.integer "revision", default: 0, null: false
    t.json "baseline"
    t.boolean "rest", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "priority_course_id"
    t.json "item_ids", default: [], null: false
    t.index ["priority_course_id"], name: "index_day_plans_on_priority_course_id"
    t.index ["study_date"], name: "index_day_plans_on_study_date", unique: true
  end

  create_table "events", force: :cascade do |t|
    t.string "actor", null: false
    t.string "op", null: false
    t.string "entity_type", null: false
    t.integer "entity_id", null: false
    t.json "before"
    t.json "after"
    t.datetime "created_at", null: false
    t.integer "agent_turn_id"
    t.integer "reverts_event_id"
    t.string "operation_id"
    t.json "operation_data"
    t.index ["agent_turn_id"], name: "index_events_on_agent_turn_id"
    t.index ["entity_type", "entity_id"], name: "index_events_on_entity_type_and_entity_id"
    t.index ["operation_id"], name: "index_events_on_operation_id"
    t.index ["operation_id"], name: "index_events_on_plan_operation", unique: true, where: "entity_type = 'DayPlan'"
    t.index ["reverts_event_id"], name: "index_events_on_reverts_event_id", unique: true
  end

  create_table "external_context_feeds", force: :cascade do |t|
    t.string "actor", null: false
    t.string "name", null: false
    t.text "content", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor", "name"], name: "index_external_context_feeds_on_actor_and_name", unique: true
    t.index ["expires_at"], name: "index_external_context_feeds_on_expires_at"
  end

  create_table "integration_tokens", force: :cascade do |t|
    t.string "name", null: false
    t.string "token_digest", null: false
    t.json "scopes", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "last_used_at"
    t.index ["name"], name: "index_integration_tokens_on_name", unique: true
    t.index ["token_digest"], name: "index_integration_tokens_on_token_digest", unique: true
  end

  create_table "items", force: :cascade do |t|
    t.integer "list_id", null: false
    t.integer "commitment_id"
    t.integer "position", default: 0, null: false
    t.string "label", null: false
    t.string "title"
    t.string "group_label"
    t.date "due_on"
    t.date "planned_on"
    t.date "done_on"
    t.text "note"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "legacy", null: false
    t.string "source_ref"
    t.boolean "completion_via_commitment", default: false, null: false
    t.index ["commitment_id"], name: "index_items_on_commitment_id"
    t.index ["done_on"], name: "index_items_on_done_on"
    t.index ["list_id", "label"], name: "index_items_on_list_id_and_label", unique: true
    t.index ["list_id", "position"], name: "index_items_on_list_id_and_position"
    t.index ["list_id"], name: "index_items_on_list_id"
    t.index ["planned_on"], name: "index_items_on_planned_on"
    t.check_constraint "typeof(position) = 'integer' AND position >= 0", name: "valid_item_position"
  end

  create_table "lists", force: :cascade do |t|
    t.integer "course_id", null: false
    t.string "name", null: false
    t.string "done_means"
    t.string "display", default: "checklist", null: false
    t.date "target_on"
    t.integer "position", default: 0, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_id", "position"], name: "index_lists_on_course_id_and_position"
    t.index ["course_id"], name: "index_lists_on_course_id"
    t.check_constraint "display IN ('grid', 'checklist', 'counter', 'slider', 'stages')", name: "valid_list_display"
    t.check_constraint "typeof(position) = 'integer' AND position >= 0", name: "valid_list_position"
  end

  create_table "progress_marks", force: :cascade do |t|
    t.integer "item_id", null: false
    t.date "on", null: false
    t.integer "percent", null: false
    t.string "actor", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["item_id", "on"], name: "index_progress_marks_on_item_id_and_on"
    t.index ["item_id"], name: "index_progress_marks_on_item_id"
    t.check_constraint "typeof(percent) = 'integer' AND percent BETWEEN 0 AND 100", name: "valid_progress_percent"
  end

  create_table "solid_cable_messages", force: :cascade do |t|
    t.binary "channel", limit: 1024, null: false
    t.binary "payload", limit: 536870912, null: false
    t.datetime "created_at", null: false
    t.integer "channel_hash", limit: 8, null: false
    t.index ["channel_hash"], name: "index_solid_cable_messages_on_channel_hash"
    t.index ["created_at"], name: "index_solid_cable_messages_on_created_at"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", limit: 1024, null: false
    t.binary "value", limit: 536870912, null: false
    t.datetime "created_at", null: false
    t.integer "key_hash", limit: 8, null: false
    t.integer "byte_size", limit: 4, null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.string "description"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_failure"
    t.text "metadata"
    t.integer "total_jobs", default: 0, null: false
    t.integer "completed_jobs", default: 0, null: false
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "batch_id"
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "study_preferences", force: :cascade do |t|
    t.string "label", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["archived_at"], name: "index_study_preferences_on_archived_at"
  end

  create_table "study_sessions", force: :cascade do |t|
    t.integer "course_id", null: false
    t.datetime "started_at", null: false
    t.datetime "ended_at"
    t.text "note"
    t.string "source", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_id"], name: "index_study_sessions_on_course_id"
    t.index ["source"], name: "one_running_study_session", unique: true, where: "ended_at IS NULL"
    t.index ["started_at"], name: "index_study_sessions_on_started_at"
    t.check_constraint "ended_at IS NOT NULL OR source = 'timer'", name: "only_timers_can_run"
    t.check_constraint "ended_at IS NULL OR ended_at > started_at", name: "positive_session_duration"
    t.check_constraint "source IN ('timer', 'manual')", name: "valid_session_source"
  end

  create_table "users", force: :cascade do |t|
    t.string "timezone", null: false
    t.integer "rollover_hour", default: 5, null: false
    t.text "ai_provider"
    t.text "ai_model"
    t.text "ai_api_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "ai_replan_model"
    t.text "ai_setup_model"
    t.datetime "tour_dismissed_at"
    t.json "past_study_days", default: [], null: false
    t.check_constraint "id = 1", name: "only_one_owner"
    t.check_constraint "rollover_hour BETWEEN 0 AND 23", name: "valid_rollover_hour"
  end

  add_foreign_key "agent_confirmations", "agent_turns"
  add_foreign_key "agent_conversations", "users"
  add_foreign_key "agent_turns", "agent_conversations"
  add_foreign_key "allocations", "commitments", on_delete: :nullify
  add_foreign_key "allocations", "courses"
  add_foreign_key "check_ins", "commitments", column: "tomorrow_focus_commitment_id", on_delete: :nullify
  add_foreign_key "check_ins", "courses", column: "tomorrow_focus_course_id", on_delete: :nullify
  add_foreign_key "commitment_evidences", "commitments"
  add_foreign_key "commitment_evidences", "commitments", column: "submission_id"
  add_foreign_key "commitment_evidences", "items"
  add_foreign_key "commitments", "courses"
  add_foreign_key "day_plans", "courses", column: "priority_course_id", on_delete: :nullify
  add_foreign_key "events", "agent_turns"
  add_foreign_key "events", "events", column: "reverts_event_id"
  add_foreign_key "items", "commitments"
  add_foreign_key "items", "lists"
  add_foreign_key "lists", "courses"
  add_foreign_key "progress_marks", "items"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "study_sessions", "courses"
end
