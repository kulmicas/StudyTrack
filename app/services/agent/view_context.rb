module Agent
  class ViewContext
    SESSION_NOTE_LIMIT = 8
    SESSION_NOTE_LENGTH = 200
    ONBOARDING_COMMITMENTS = 150

    attr_reader :today

    def initialize(owner)
      @study_day = StudyDay.new(owner)
      @now = Time.current
      @today = @study_day.date_at(@now)
    end

    def resolve(view:, entity_id: nil)
      case view
      when "course"
        course = Course.find_by(id: entity_id)
        return { view: "course", **course_context(course, include_session_notes: true) } if course
      when "courses"
        return { view: "courses", courses: planning[:courses] }
      when "progress"
        return { view: "progress", days: (today - 6..today).map { |date|
          { date:, planned_minutes: Allocation.where(study_date: date).sum(:minutes), recorded_minutes: activity(date).total_minutes }
        } }
      end
      { view: "today", **planning }
    end

    def planning(include_session_notes: true)
      courses = Course.active.order(:id).limit(25).to_a
      dates = [ today, today + 1 ]
      allocations = Allocation.where(study_date: dates, course_id: courses.first(24).map(&:id)).order(:study_date, :course_id)
      recent = activity(dates.first)
      {
        study_date: dates.first,
        next_study_date: dates.last,
        courses: courses.first(24).map { |course| course_details(course).merge(recorded_minutes: recent.minutes_for(course)) },
        plans: plan_details(dates),
        more_courses: courses.size > 24,
        **coursework(courses.first(24).map(&:id), dates),
        allocations: allocations.map { |row| allocation_details(row) },
        standing_preferences: standing_preferences,
        running_timer: StudySession.running.pick(:id, :course_id),
        recent_sessions: recent.sessions.last(8).map { |session|
          details = session.slice(:id, :course_id, :started_at, :ended_at)
          details[:note] = session.note&.truncate(SESSION_NOTE_LENGTH) if include_session_notes
          details
        }
      }
    end

    # The nightly check-in run: the day's facts, open coursework to plan from, recent check-ins
    # and the owner's answers. Everything the assistant needs in one message, so it can act at once.
    def check_in(date:, tomorrow_revision:)
      facts = CheckInFacts.new(study_day: @study_day, date:, now: @now)
      courses = Course.active.order(:id).limit(24).to_a
      lists = List.active.where(course_id: courses.map(&:id)).order(:course_id, :position, :id).limit(16).to_a
      open_items = Item.open.where(list_id: lists.map(&:id)).order(:position, :id).group_by(&:list_id)
      record = CheckIn.for_date(date)
      {
        study_date: date,
        next_study_date: date + 1,
        late: date != today,
        tomorrow_revision:,
        local_time: @study_day.timezone.to_local(@now).strftime("%H:%M"),
        answers: record && check_in_answers(record),
        day: facts.snapshot.except("study_date"),
        retrospective_session_notes: retrospective_session_notes(facts.activity),
        slipped_items: Item.open.where(list_id: lists.map(&:id), planned_on: ...date).order(:planned_on).limit(10)
          .map { |item| item_details(item) },
        courses: courses.map { |course| course_details(course) },
        lists: lists.map { |list|
          list.slice(:id, :course_id, :display, :target_on).merge(name: list.name.truncate(100),
            next_open: open_items.fetch(list.id, []).first(6).map { |item| item_details(item) })
        },
        commitments_next_14_days: Commitment.where(course_id: courses.map(&:id), due_on: ..date + 14).upcoming
          .by_cutoff(@study_day).first(10).map { |commitment| commitment_details(commitment) },
        tomorrow_allocations: Allocation.where(study_date: date + 1).order(:course_id).map { |row| allocation_details(row) },
        standing_preferences: standing_preferences,
        # Context for noticing patterns in the retrospective; never for sizing a plan.
        recent_check_ins: CheckIn.where(study_date: date - 7...date).order(:study_date)
          .map { |row| { study_date: row.study_date, got_in_the_way: row.obstacle_labels, verdict: row.verdict&.truncate(160) } },
        week_minutes: (date - 6..date).to_h { |date| [ date, activity(date).total_minutes ] }
      }
    end

    # "Re-plan today": the planning context plus the rest of today per course. Targets are day
    # totals, so a new target is what's recorded plus what's left.
    def replan(time_left: nil, reasons: [], note: nil)
      activity = activity(today)
      plan = DayPlan.for_date(today)
      targets = Allocation.where(study_date: today).index_by(&:course_id)
      running = StudySession.running.first
      courses = Course.active.order(:id).limit(24).to_a
      done_today = plan.items.includes(:commitment).select(&:done?).map(&:id)
      planning.merge(
        rest_of_today: {
          local_time: @study_day.timezone.to_local(@now).strftime("%H:%M"),
          minutes_until_rollover: ((@study_day.boundary(today + 1) - @now) / 60).floor,
          owner_time_left: time_left, reasons:, note:,
          today_revision: plan.revision,
          courses: courses.map { |course|
            target = targets[course.id]&.minutes
            recorded = activity.minutes_for(course)
            { course_id: course.id, name: course.name.truncate(120), target_minutes: target, recorded_minutes: recorded,
              remaining_minutes: target && [ target - recorded, 0 ].max, running: running&.course_id == course.id }
          },
          finished_item_ids: done_today,
          running_timer: running && { course_id: running.course_id, elapsed_minutes: ((@now - running.started_at) / 60).floor }
        }
      )
    end

    # The owner's answers, labelled for the planner. The self-grade is the owner's own record.
    def check_in_answers(record)
      focus = if (commitment = record.tomorrow_focus_commitment)
        { deadline: commitment_details(commitment) }
      elsif (course = record.tomorrow_focus_course)
        { course: course_details(course) }
      end
      {
        self_grade: { value: record.my_rating, word: record.rating_word, use: "the owner's own record; acknowledge it, never plan from it" },
        how_today_went: record.my_words,
        what_got_in_the_way: record.obstacle_labels,
        tomorrow: {
          load: record.tomorrow_load,
          matters_most: focus,
          notes: record.notes_for_tomorrow
        }
      }
    end

    # Course chat opts into the retrospective. The planning tool uses the default projection.
    def course_context(course, include_session_notes: false)
      context = { course: course_details(course).merge(brief_md: course.brief_md&.truncate(800)), **course_activity(course),
        **coursework([ course.id ], [ today, today + 1 ], item_samples: true) }
      context[:retrospective_session_notes] = course_session_notes(course) if include_session_notes
      context
    end

    # Agent-led course setup and first plan for today: active courses with their briefs and
    # counts, existing coursework (with item samples), and today's plan revision and time left.
    def onboarding
      courses = Course.active.order(:id).limit(24).to_a
      course_ids = courses.map(&:id)
      commitment_counts = Commitment.where(course_id: course_ids).upcoming.group(:course_id).count
      open_item_counts = Item.open.joins(:list).merge(List.active).where(lists: { course_id: course_ids })
        .group("lists.course_id").count
      {
        study_date: today,
        next_study_date: today + 1,
        local_time: @study_day.timezone.to_local(@now).strftime("%H:%M"),
        timezone: @study_day.timezone.name,
        minutes_until_rollover: ((@study_day.boundary(today + 1) - @now) / 60).floor,
        courses: courses.map { |course|
          course_details(course).merge(
            brief_md: course.brief_md&.truncate(400),
            upcoming_commitments: commitment_counts.fetch(course.id, 0),
            open_items: open_item_counts.fetch(course.id, 0)
          )
        },
        plans: plan_details([ today ]),
        allocations: Allocation.where(study_date: today, course_id: course_ids).order(:course_id)
          .map { |row| allocation_details(row) },
        standing_preferences: standing_preferences,
        # Every deadline on record, resolved ones too, so a re-sent course updates instead of duplicating.
        commitments_on_record: Commitment.where(course_id: course_ids).order(:course_id, :due_on, :due_time, :id)
          .limit(ONBOARDING_COMMITMENTS).map { |commitment|
            commitment.slice(:id, :course_id, :due_on, :due_time, :kind, :outcome).merge(title: commitment.title.truncate(120))
          },
        **coursework(course_ids, [ today ], item_samples: true)
      }
    end

    private
      def retrospective_session_notes(activity)
        activity.sessions.select { |session| session.note.present? }.last(SESSION_NOTE_LIMIT).map do |session|
          { course_id: session.course_id, course: session.course.name.truncate(120), note: session.note.truncate(SESSION_NOTE_LENGTH) }
        end
      end

      def course_session_notes(course)
        sessions = course.study_sessions.where(ended_at: ..@now).where.not(note: [ nil, "" ]).select(:id, :ended_at, :note)
        recent = sessions.find_each(batch_size: SESSION_NOTE_LIMIT, cursor: %i[ended_at id], order: %i[desc desc])
          .lazy.select { |session| session.note.present? }.first(SESSION_NOTE_LIMIT)
        recent.map do |session|
          { study_date: @study_day.date_at(session.ended_at), note: session.note.truncate(SESSION_NOTE_LENGTH) }
        end
      end

      def plan_details(dates)
        dates.map do |date|
          plan = DayPlan.for_date(date)
          { study_date: date, revision: plan.revision, state: plan.state(activity: activity(date)),
            selected_item_ids: plan.items.limit(200).ids, baseline: plan.baseline }
        end
      end

      def course_details(course)
        { id: course.id, name: course.name.truncate(120), color: course.color, archived: course.archived_at.present? }
      end

      def coursework(course_ids, dates, item_samples: false)
        lists = List.active.where(course_id: course_ids).order(:id).limit(12).to_a
        items_by_list = Item.where(list_id: lists.map(&:id), archived_at: nil).includes(:commitment).group_by(&:list_id)
        planned = Item.open.where(list_id: List.active.where(course_id: course_ids), planned_on: dates)
          .reorder(:planned_on, :id).limit(12)
        commitments = Commitment.where(course_id: course_ids).upcoming.by_cutoff(@study_day).first(10)
        resolved_today = Commitment.where(course_id: course_ids, resolved_at: @study_day.interval(today))
          .order(resolved_at: :desc).limit(10)

        {
          lists: lists.map { |list| list_details(list, items_by_list.fetch(list.id, []), item_samples:) },
          planned_items: planned.map { |item| item_details(item) },
          commitments: commitments.map { |commitment| commitment_details(commitment) },
          # Today's "Coming up" card also lists these, so the owner may ask about them.
          resolved_today: resolved_today.map { |commitment| commitment_details(commitment).merge(outcome: commitment.outcome) }
        }
      end

      def list_details(list, items, item_samples:)
        facts = ListFacts.new(list:, today:, items:)
        summary = list.slice(:id, :course_id, :display, :target_on).merge(
          name: list.name.truncate(100), done: facts.done_count, remaining: facts.remaining_count,
          needed_per_day: facts.needed_per_day&.round(2),
          next_due: facts.next_due && item_details(facts.next_due), slipped: facts.slipped.size,
          past_due: items.count { |item| !item.done? && item.due_on && item.due_on < today }
        )
        summary[:items] = items.reject(&:done?).first(8).map { |item| item_details(item) } if item_samples
        summary
      end

      def commitment_details(commitment)
        commitment.slice(:id, :course_id, :due_on, :due_time, :due_timezone, :kind).merge(
          title: commitment.title.truncate(120), cutoff_at: commitment.cutoff(@study_day),
          overdue: commitment.overdue?(@study_day, now: @now))
      end

      def item_details(item)
        item.slice(:id, :list_id, :due_on, :planned_on, :commitment_id, :source, :source_ref).merge(label: item.label.truncate(100))
      end

      def course_activity(course)
        recent = activity(today)
        plans = course.allocations.where(study_date: [ today, today + 1 ]).order(:study_date)
        { study_date: today, next_study_date: today + 1, recorded_minutes: recent.minutes_for(course),
          allocations: plans.map { |plan| allocation_details(plan) }, plans: plan_details([ today, today + 1 ]) }
      end

      def allocation_details(row)
        row.slice(:study_date, :course_id, :minutes).merge(nudge: row.nudge&.truncate(240))
      end

      def activity(date)
        DayActivity.new(study_day: @study_day, date: date, now: @now)
      end

      def standing_preferences
        StudyPreference.active.order(:id).limit(StudyPreference::MAX_ACTIVE).map do |pref|
          { id: pref.id, label: pref.label }
        end
      end
  end
end
