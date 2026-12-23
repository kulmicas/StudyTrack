module Agent
  class Tools
    INTEGER = { type: "integer" }.freeze
    STRING = { type: "string" }.freeze

    NULLABLE_DATE = { type: %w[string null], description: "ISO date (YYYY-MM-DD) or null." }.freeze
    LABELS = { type: "array", items: STRING, minItems: 1, maxItems: 50 }.freeze
    ALLOCATION_ENTRIES = {
      type: "array", items: {
        type: "object", properties: { course_id: INTEGER, minutes: { type: %w[integer null] }, nudge: STRING,
          commitment_id: { type: %w[integer null], description: "The open deadline of this course the time is for, or null." } },
        required: %w[course_id minutes], additionalProperties: false
      }
    }.freeze
    LIST_ENTRIES = {
      type: "array", maxItems: 50, items: {
        type: "object",
        properties: { label: STRING, title: STRING, group_label: STRING, due_on: NULLABLE_DATE,
          note: STRING, commitment_id: INTEGER, position: INTEGER, completion_via_commitment: { type: "boolean" },
          source: { type: "string", enum: %w[material commitment owner] }, source_ref: STRING },
        required: %w[label source source_ref], additionalProperties: false
      }
    }.freeze

    DEFINITIONS = {
      get_planning_context: [ "Read study dates, active courses, allocations, coursework, and today's sessions.",
        { course_id: INTEGER }, [] ],
      replan_day: [ "Adjust one study day atomically in a single call. entries patch course targets: a course you leave out keeps its current minutes, and minutes null removes a course's time. To make the day only certain courses, list every currently planned course and give the others null. item_ids, when given, replaces the complete item selection. matters_most_course_id marks the one planned course the day is judged by (null for none; leave it out to keep the current choice). Use the current revision from context and a unique operation ID, reusing it on retry. Use agree or rest only with owner agreement. To mark rest, pass an empty entries array and omit item_ids. Returns recorded and remaining minutes.",
        { study_date: STRING, operation_id: STRING, expected_revision: INTEGER, entries: ALLOCATION_ENTRIES,
          item_ids: { type: "array", items: INTEGER }, matters_most_course_id: { type: %w[integer null] }, decision: { type: "string", enum: %w[agree rest provisional] } },
        %w[study_date operation_id expected_revision entries] ],
      upsert_course: [ "Create a new course (omit course_id; omit color to assign an unused palette color) or update an existing course from context by passing its course_id. Create new courses first and use the returned id for upsert_commitment and upsert_list. weekly_minutes is how much time the owner says they want to give the course in a normal week (null to clear); never set it on your own judgment.",
        { course_id: INTEGER, name: STRING, color: STRING, brief_md: STRING, weekly_minutes: { type: %w[integer null] } }, [] ],
      request_course_archive: [ "Request owner confirmation to archive an active course.",
        { course_id: INTEGER }, %w[course_id] ],
      upsert_list: [ "Create or update a course list and merge supplied items by exact label. Other items stay unchanged.",
        { course_id: INTEGER, list_id: INTEGER, name: STRING, done_means: STRING, display: { type: "string", enum: List::DISPLAYS - [ "slider" ] },
          target_on: NULLABLE_DATE, position: INTEGER, items: LIST_ENTRIES }, %w[course_id] ],
      mark_items: [ "Record the owner's reported completion for exact item labels in a list. Use an ISO study date.",
        { list_id: INTEGER, labels: LABELS, done_on: STRING }, %w[list_id labels done_on] ],
      upsert_commitment: [ "Create or update a course commitment by ID. Use an ISO due date. Give a local time (HH:MM) only when the source states one for this commitment.",
        { course_id: INTEGER, commitment_id: INTEGER, title: STRING, due_on: STRING, due_time: STRING, due_timezone: STRING,
          kind: { type: "string", enum: Commitment::KINDS,
            description: "submission: work handed in (problem set, report). exam: an exam, midterm or test the owner sits. gate: an eligibility requirement that must be met to take or pass something. task: any other dated obligation." },
          note: STRING },
        %w[course_id title due_on] ],
      save_check_in: [ "In a check-in run, save your candid, practical Markdown summary. The first line appears on Today.",
        { summary_md: STRING }, %w[summary_md] ],
      link_commitment_evidence: [ "Link one existing item or submission to a gate when the owner or source material confirms it contributes. A source can count for multiple gates. Only the owner resolves eligibility.",
        { commitment_id: INTEGER, item_id: INTEGER, submission_id: INTEGER }, %w[commitment_id] ],
      set_commitment_outcome: [ "Record a commitment outcome. Dropping a commitment needs owner confirmation.",
        { commitment_id: INTEGER, outcome: { type: "string", enum: Commitment::OUTCOMES } }, %w[commitment_id outcome] ],
      request_commitment_delete: [ "Request owner confirmation to delete a commitment that should not exist: a duplicate or a mistake. Real work the owner stops tracking is dropped instead.",
        { commitment_id: INTEGER }, %w[commitment_id] ],
      upsert_preference: [ "Save or update a durable standing study preference stated by the owner (for example off-days, course priority, or pacing limits). Pass preference_id to edit an existing one.",
        { preference_id: INTEGER, label: STRING }, %w[label] ],
      remove_preference: [ "Remove an existing standing study preference by ID when the owner says it no longer applies.",
        { preference_id: INTEGER }, %w[preference_id] ]
    }.freeze

    class Adapter < RubyLLM::Tool
      def initialize(name, definition, registry)
        @name = name.to_s
        @description, properties, required = definition
        @schema = { type: "object", properties:, required:, additionalProperties: false }
        @registry = registry
      end

      attr_reader :name, :description

      def parameters_schema = @schema

      def execute(**arguments)
        @registry.execute(name, arguments)
      end
    end

    def initialize(turn, &check_deadline)
      @turn = turn
      @check_deadline = check_deadline
    end

    def adapters
      definitions.map { |name, definition| Adapter.new(name, definition, self) }
    end

    def execute(name, arguments)
      ApplicationRecord.transaction do
        @turn.reload
        raise Ops::Command::Rejected, "The turn is no longer active." unless @turn.running? && !@turn.expired?

        raise ArgumentError unless definitions.key?(name.to_sym)

        @check_deadline.call
        verify_check_in! if check_in_date
        Current.set(agent_turn: @turn) { public_send(name, **arguments) }
      end
    rescue Ops::Command::Rejected => error
      { error: error.message }
    rescue ActiveRecord::RecordNotFound
      { error: "The requested study record was not found." }
    rescue ActiveRecord::RecordInvalid => error
      { error: error.record.errors.full_messages.join(", ") }
    rescue ArgumentError, TypeError, KeyError
      { error: "Arguments did not match the tool schema." }
    end

    def get_planning_context(course_id: nil)
      context = ViewContext.new(@turn.user)
      # Check-in already supplies notes for the reviewed study day in its retrospective context.
      return context.planning(include_session_notes: check_in_date.nil?) unless course_id

      context.course_context(Course.find(record_id(course_id)))
    end

    def replan_day(study_date:, entries:, operation_id:, expected_revision:, item_ids: nil, decision: nil, matters_most_course_id: :keep)
      date = study_date!(study_date)
      today = StudyDay.new(@turn.user).date_at
      raise Ops::Command::Rejected, "Choose today or tomorrow using planning context." unless date.in?([ today, today + 1 ])
      if (plan_date = @turn.check_in_plan_date)
        unless plan_date == today + 1 && date == plan_date
          raise Ops::Command::Rejected, "This follow-up can only change its original plan (#{plan_date}) while it is still tomorrow. Ask the owner which day they mean and direct them to Ask StudyTrack for a different day."
        end
      end
      if check_in_date
        unless check_in_date == today && date == today + 1 && expected_revision == @turn.view_context["tomorrow_revision"]
          raise Ops::Command::Rejected, "This check-in cannot change the current plan. Review it with the owner."
        end
        decision = "agree" unless decision == "rest"
      end
      raise ArgumentError unless valid_plan_entries?(entries) && (item_ids.nil? || item_ids.is_a?(Array) && item_ids.size <= 200)
      raise ArgumentError unless matters_most_course_id.in?([ :keep, nil ]) || record_id(matters_most_course_id)
      keep_named_deadline!(date, entries, item_ids) if check_in_date
      keep_finished_work!(date, entries, item_ids) if replan?

      Ops::ReplanDay.call(actor: @turn.actor, study_date: date, entries: entries.map(&:symbolize_keys),
        operation_id:, expected_revision:, item_ids:, decision:, matters_most: matters_most_course_id)
    end

    def upsert_course(course_id: nil, name: nil, color: nil, brief_md: nil, **weekly)
      course = Ops::UpsertCourse.call(actor: @turn.actor, course_id: optional_id(course_id),
        **{ name:, color:, brief_md: }.compact, **weekly.slice(:weekly_minutes))
      course.slice(:id, :name, :color, :brief_md, :weekly_minutes)
    end

    def request_course_archive(course_id:)
      request_confirmation("archive_course", course_id: record_id(course_id))
    end

    def upsert_list(course_id:, list_id: nil, name: nil, items: nil, **attributes)
      values = attributes.slice(:done_means, :display, :target_on, :position)
      values[:target_on] = study_date!(values[:target_on]) if values[:target_on]
      list = Ops::UpsertList.call(actor: @turn.actor, course_id: record_id(course_id), list_id: optional_id(list_id),
        name:, items: list_entries(items), merge_items: true, **values)
      list.slice(:id, :course_id, :name, :display).merge(
        items: list.items.where(archived_at: nil).order(:position, :id).limit(50).map { |item| item.slice(:id, :label) }
      )
    end

    def mark_items(list_id:, labels:, done_on:)
      items = Ops::MarkItems.call(actor: @turn.actor, list_id: record_id(list_id), labels: item_labels(labels),
        done_on: study_date!(done_on), today: StudyDay.new(@turn.user).date_at)
      items.map { |item| item.slice(:id, :label, :done_on) }
    end

    def upsert_commitment(course_id:, title:, due_on:, commitment_id: nil, **attributes)
      commitment = Ops::UpsertCommitment.call(actor: @turn.actor, course_id: record_id(course_id), title:,
        due_on: study_date!(due_on), commitment_id: optional_id(commitment_id), **attributes.slice(:due_time, :due_timezone, :kind, :note))
      commitment.slice(:id, :course_id, :title, :due_on, :due_time, :due_timezone, :kind, :outcome)
    end

    def link_commitment_evidence(commitment_id:, item_id: nil, submission_id: nil)
      link = Ops::LinkCommitmentEvidence.call(actor: @turn.actor, commitment_id: record_id(commitment_id),
        item_id: optional_id(item_id), submission_id: optional_id(submission_id))
      link.slice(:id, :commitment_id, :item_id, :submission_id).merge(completed: link.completed?)
    end

    def set_commitment_outcome(commitment_id:, outcome:)
      id = record_id(commitment_id)
      raise ArgumentError unless Commitment::OUTCOMES.include?(outcome)

      return request_confirmation("drop_commitment", commitment_id: id) if outcome == "dropped"

      commitment = Ops::SetCommitmentOutcome.call(actor: @turn.actor, commitment_id: id, outcome:)
      commitment.slice(:id, :title, :outcome)
    end

    def request_commitment_delete(commitment_id:)
      request_confirmation("delete_commitment", commitment_id: record_id(commitment_id))
    end

    def save_check_in(summary_md:)
      raise ArgumentError unless check_in_date && summary_md.is_a?(String) && summary_md.present?

      check_in = Ops::SaveCheckIn.call(actor: @turn.actor, study_date: check_in_date, agent_summary_md: summary_md)
      check_in.slice(:study_date, :agent_summary_md)
    end

    def upsert_preference(label:, preference_id: nil)
      pref = Ops::UpsertPreference.call(actor: @turn.actor, label:, preference_id: optional_id(preference_id))
      pref.slice(:id, :label)
    end

    def remove_preference(preference_id:)
      pref = Ops::RemovePreference.call(actor: @turn.actor, preference_id: record_id(preference_id))
      pref.slice(:id, :label, :archived_at)
    end

    private
      def definitions
        return DEFINITIONS.slice(:get_planning_context, :replan_day) if replan?
        return DEFINITIONS.except(:save_check_in) unless @turn.view_context["mode"] == "check_in"
        return DEFINITIONS.slice(:get_planning_context) unless check_in_date
        return DEFINITIONS.slice(:get_planning_context, :save_check_in, :upsert_preference) if @turn.view_context["late"]

        DEFINITIONS.slice(:get_planning_context, :replan_day, :save_check_in, :upsert_preference)
      end

      def replan? = @turn.view_context["mode"] == "replan"

      # A re-plan changes only the rest of today: no target below what's recorded, the running
      # timer's course stays planned, and finished items stay selected.
      def keep_finished_work!(date, entries, item_ids)
        study_day = StudyDay.new(@turn.user)
        raise Ops::Command::Rejected, "A re-plan changes only today." unless date == study_day.date_at

        activity = DayActivity.new(study_day:, date:, now: Time.current)
        running = StudySession.running.pick(:course_id)
        courses = Course.where(id: entries.map { |entry| entry["course_id"] || entry[:course_id] }).index_by(&:id)
        entries.each do |entry|
          row = entry.symbolize_keys
          course = courses[row[:course_id]] or next
          recorded = activity.minutes_for(course)
          if row[:minutes].nil? ? (recorded.positive? || course.id == running) : row[:minutes] < recorded
            raise Ops::Command::Rejected, "Keep at least the #{recorded} min already recorded for #{course.name}; set the new day total."
          end
        end
        return if item_ids.nil?

        finished = DayPlan.for_date(date).items.includes(:commitment).select(&:done?).map(&:id)
        unless (finished - item_ids).empty?
          raise Ops::Command::Rejected, "Keep finished items selected: #{finished.join(", ")}."
        end
      end

      # The deadline the owner named at check-in is what its course's time is for. A model tends to swap
      # in a nearer one, so the first plan is held to the answer; the owner can change it in the chat.
      # Work for another deadline would let the day count as kept without touching the one they named.
      def keep_named_deadline!(date, entries, item_ids)
        deadline = CheckIn.for_date(check_in_date)&.tomorrow_focus_commitment or return
        entry = entries.map(&:symbolize_keys).find { |row| row[:course_id] == deadline.course_id }
        return unless entry && entry[:minutes].to_i.positive?

        other_work = Item.where(id: item_ids).joins(:list).where(lists: { course_id: deadline.course_id })
          .where.not(commitment_id: [ nil, deadline.id ]).where("planned_on IS NOT ?", date).ids
        return if entry[:commitment_id] == deadline.id && other_work.empty?

        raise Ops::Command::Rejected, "The owner chose “#{deadline.title}” as what matters most. Set commitment_id #{deadline.id} " \
          "on that course's entry and select only work for it, or none if it has none" \
          "#{" (leave out #{other_work.join(", ")}, which serve another deadline)" if other_work.any?}. Name any nearer deadline as the trade-off."
      end

      # Only the initial review uses the saved answers and their recorded plan revision.
      def check_in_date
        return unless @turn.view_context["mode"] == "check_in"

        value = @turn.view_context["check_in_date"]
        Date.iso8601(value) if value
      end

      def verify_check_in!
        record = CheckIn.find_by!(study_date: check_in_date)
        event_id = Event.where(entity_type: "CheckIn", entity_id: record.id, actor: "owner").maximum(:id)
        unless event_id == @turn.view_context["check_in_event_id"]
          raise Ops::Command::Rejected, "The owner updated this check-in."
        end
      end

      def valid_plan_entries?(entries)
        entries.is_a?(Array) && entries.size <= 50 && entries.all? do |entry|
          entry.is_a?(Hash) && entry.deep_symbolize_keys.then do |row|
            row.keys.difference(%i[course_id minutes nudge commitment_id]).empty? &&
              row[:course_id].is_a?(Integer) && row.key?(:minutes) &&
              (row[:minutes].nil? || row[:minutes].is_a?(Integer)) &&
              (row[:commitment_id].nil? || row[:commitment_id].is_a?(Integer)) &&
              (row[:nudge].nil? || row[:nudge].is_a?(String) && row[:nudge].length <= 240)
          end
        end
      end

      def request_confirmation(action, **arguments)
        confirmation = Ops::RequestAgentConfirmation.call(actor: @turn.actor, turn: @turn, action:, **arguments)
        { confirmation_id: confirmation.id, status: confirmation.status }
      end

      def list_entries(items)
        return if items.nil?
        raise ArgumentError unless items.is_a?(Array) && items.size <= 50 && items.all?(Hash)

        items.map do |raw|
          entry = raw.symbolize_keys
          entry[:due_on] = study_date!(entry[:due_on]) if entry[:due_on]
          entry
        end
      end

      def item_labels(labels)
        raise ArgumentError unless labels.is_a?(Array) && labels.size.in?(1..50) && labels.all?(String)

        labels
      end

      def study_date!(value)
        raise ArgumentError unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

        Date.iso8601(value)
      end

      def optional_id(id)
        record_id(id) unless id.nil?
      end

      def record_id(id)
        raise ArgumentError unless id.is_a?(Integer) && id.positive?

        id
      end
  end
end
