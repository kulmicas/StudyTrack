module AgentChatsHelper
  def check_in_composer_id(date)
    "check-in-message-#{date.iso8601}"
  end

  def agent_view_context
    case controller_name
    when "courses"
      action_name == "show" ? { view: "course", entity_id: params[:id] } : { view: "courses" }
    when "progress" then { view: "progress" }
    else { view: "today" }
    end
  end

  def agent_confirmation_copy(confirmation)
    case confirmation.action
    when "archive_course"
      name = confirmation.before.dig("course", "name")
      [ "Archive #{name}?", "Its history stays in StudyTrack.", "Archive course" ]
    when "drop_commitment"
      title = confirmation.before.dig("commitment", "title")
      [ "Drop #{title}?", "This removes the commitment from upcoming work.", "Drop commitment" ]
    when "delete_commitment"
      commitment = confirmation.before["commitment"] || {}
      due = commitment["due_on"] && agent_change_date(commitment["due_on"])
      [ "Delete #{commitment["title"]}?", "Removes this deadline#{" (due #{due})" if due} completely, for duplicates or mistakes.", "Delete commitment" ]
    when "clear_plan"
      date = confirmation.arguments.fetch("study_date")
      entries = confirmation.arguments.fetch("entries")
      names = Course.where(id: entries.pluck("course_id")).pluck(:id, :name).to_h
      changes = entries.map do |entry|
        name = names[entry.fetch("course_id")] || "Course"
        minutes = entry.fetch("minutes")
        "#{name} · #{minutes.nil? ? 'remove allocation' : "#{minutes} min"}"
      end
      [ "Update the plan for #{date}?", changes.join(", "), "Update plan" ]
    end
  end

  LONG_MESSAGE_LINES = 10
  LONG_MESSAGE_CHARS = 700

  # The opening of a long owner message, or nil when the message is short enough to show whole.
  def chat_message_preview(message)
    lines = message.to_s.lines
    return if lines.size <= LONG_MESSAGE_LINES && message.length <= LONG_MESSAGE_CHARS

    preview = lines.first(6).join.rstrip.truncate(400, separator: " ", omission: "…")
    preview.end_with?("…") ? preview : "#{preview}…"
  end

  # "Mon 30 Nov" for a stored ISO study date.
  def agent_change_date(value)
    Date.iso8601(value.to_s).strftime("%a %-d %b")
  rescue Date::Error
    value
  end

  def agent_visible_changes(turn)
    Event.by_agent.where(agent_turn_id: turn.id).where.not(entity_type: "CheckIn").includes(:reversal).order(:id).to_a
      .select { |event| event.operation_id.nil? || event.entity_type == "DayPlan" || (event.entity_type == "Course" && event.op == "apply_course_intake") }
      .reject { |event| event.entity_type == "List" && event.op == "upsert_course" && (event.after || {})["name"] == "Loose" }
  end

  def agent_changes_summary(events)
    counts = Hash.new(0)
    events.each do |event|
      category = case event.entity_type
      when "Course" then "course"
      when "Commitment" then "deadline"
      when "List" then "list"
      when "Item" then "item"
      when "DayPlan", "Allocation" then "plan"
      when "StudyPreference" then "preference"
      else "change"
      end
      counts[category] += 1
    end
    counts.map { |name, count| pluralize(count, name) }.join(" · ")
  end

  def agent_change_label(event)
    state = event.after || event.before
    case event.entity_type
    when "DayPlan"
      result = event.operation_data.fetch("result")
      totals = result.fetch("remaining")
      changed = totals.select { |row| row["target_changed"] || row["change"].nonzero? }.map do |row|
        "#{row['course']} #{row['before']} → #{row['after']} min left (#{row['recorded']} done)"
      end
      added = result.fetch("items_added", []).size
      removed = result.fetch("items_removed", []).size
      changed << "#{pluralize(added, "item")} selected" if added.positive?
      changed << "#{pluralize(removed, "item")} removed" if removed.positive?
      priority = event.after && event.after["priority_course_id"]
      if priority && priority != event.before&.fetch("priority_course_id", nil)
        changed << "#{Course.find_by(id: priority)&.name || "Course"} matters most"
      end
      title = if state["rest"] then "Rest day recorded"
      elsif state["baseline"] then "Day plan updated"
      else "Provisional plan edited"
      end
      [ title, agent_change_date(state["study_date"]), *changed ].compact.join(" · ")
    when "Allocation"
      course = Course.find_by(id: state["course_id"])&.name || "Course ##{state['course_id']}"
      minutes = event.after ? "#{state['minutes']} min" : "allocation removed"
      [ course, agent_change_date(state["study_date"]), minutes ].compact.join(" · ")
    when "Course"
      action = if state["archived_at"]
        "Archive"
      elsif event.before
        "Updated course"
      else
        "Added course"
      end
      "#{action} · #{state['name']}"
    when "StudySession"
      "Session ##{state['id']} · #{state['note'].presence || 'Note cleared'}"
    when "Commitment"
      if event.op == "set_commitment_outcome"
        "Recorded outcome · #{state['title']} (#{state['outcome']})"
      else
        action = event.before ? "Updated deadline" : "Added deadline"
        due = state["due_on"].present? ? agent_change_date(state["due_on"]) : nil
        [ action, state["title"], due ].compact.join(" · ")
      end
    when "List"
      action = event.before ? "Updated list" : "Added list"
      "#{action} · #{state['name']}"
    when "Item"
      action = if event.op == "mark_items"
        "Marked done"
      elsif event.before
        "Updated item"
      else
        "Added item"
      end
      "#{action} · #{state['label']}"
    when "CommitmentEvidence"
      gate = Commitment.find_by(id: state["commitment_id"])
      "Linked evidence · #{gate&.title || "Eligibility gate"}"
    when "CheckIn"
      "Check-in summary · #{state['study_date']}"
    when "ProgressMark"
      "Progress estimate · #{state['percent']}%"
    when "StudyPreference"
      action = if state["archived_at"]
        "Removed preference"
      elsif event.before
        "Updated preference"
      else
        "Saved preference"
      end
      "#{action} · #{state['label']}"
    else
      "#{event.op.humanize} · ##{event.entity_id}"
    end
  end
end
