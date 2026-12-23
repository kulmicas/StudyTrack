class DemoData
  COURSES = [
    { name: "Linear Algebra", color: "#e85d6a" },
    { name: "Organic Chemistry", color: "#19a7ce" },
    { name: "Software Project", color: "#4664d9" },
    { name: "History of Architecture", color: "#f4c95d" }
  ].freeze

  # Minutes per course for the six study days before today, taken from the design's weekly chart:
  # Linear Algebra, Organic Chemistry, Software Project, History of Architecture. The last entry is
  # yesterday, the design's rest day. Today's plan is set separately.
  WEEKLY = [
    [ 55, 38, 32, 17 ],
    [ 42, 27, 22, 17 ],
    [ 60, 51, 34, 20 ],
    [ 35, 24, 25, 12 ],
    [ 63, 58, 30, 20 ],
    nil
  ].freeze

  # Self-grades for the 6th to the 2nd previous study day, matching the design. Yesterday was rest
  # and today stays open until the evening check-in.
  GRADES = { 6 => 4, 5 => 3, 4 => 4, 3 => 2, 2 => 4 }.freeze

  # The eleven weeks before the design week, for Review's 12-week trend. Each week has a planned day
  # (minutes per course, scaled by PLAN) and the share of it studied (MET, with Organic Chemistry on
  # its own share). The story: a slow build, a solid run on plan, a two-week dip, then a recovery,
  # with Organic Chemistry falling behind in the last month. One rest day a week, on the same
  # weekday as the design's rest day. Index 0 is the week just before the design week.
  OLDER_WEEKS = 11
  BASE_DAY = [ 55, 45, 30, 20 ].freeze
  PLAN = [ 1.0, 0.9, 0.9, 1.0, 1.0, 1.0, 0.95, 0.9, 0.85, 0.8, 0.8 ].freeze
  MET = [ 0.9, 0.55, 0.5, 1.0, 1.0, 0.85, 0.9, 0.8, 0.75, 0.7, 0.65 ].freeze
  ORGANIC_MET = [ 0.35, 0.3, 0.4, 1.0, 1.0, 0.8, 0.85, 0.8, 0.7, 0.7, 0.6 ].freeze
  OLDER_NOTES = {
    9 => "Problem set took the whole evening, but it’s done.",
    16 => "Lab report draft ate the day. Chemistry reading slipped again.",
    23 => "Tired after the seminar. Kept it short.",
    37 => "Good rhythm this week. Mornings work best."
  }.freeze

  def self.load(now: Time.current, timezone: "Europe/Helsinki")
    new(now:, timezone:).load
  end

  def initialize(now:, timezone:)
    @owner = Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone:, rollover_hour: 5 },
      courses: COURSES)
    @owner.update!(tour_dismissed_at: now)
    @day = StudyDay.new(@owner)
    @now = now
    @today = @day.date_at(now)
    @linear, @organic, @software, @history = Course.order(:id).to_a
  end

  def load
    load_coursework
    load_older_history
    load_history
    plan(@today, [ 60, 60, 30, 20 ], picks: @today_items, decision: "agree", matters_most: @linear.id,
      deadlines: { @linear => "PS4 Determinants", @organic => "Lab report 5" })
    Ops::MarkItems.call(actor: "owner", list_id: @textbook.id,
      labels: [ "2.1 Determinants in-text questions" ], done_on: @today, today: @today)
    @owner
  end

  private
    def load_coursework
      { @linear => 360, @organic => 300, @software => 180 }.each do |course, weekly_minutes|
        Ops::UpsertCourse.call(actor: "owner", course_id: course.id, weekly_minutes:)
      end
      brief(@linear, "Work through the determinants chapter and hand in each problem set on Moodle.")
      brief(@organic, "Finish the lab report sections and keep the reaction mechanisms in review.")
      brief(@software, "Ship the login flow, then keep the project board and the test suite green.")
      brief(@history, "Read and compare the assigned plates ahead of the seminar. No submitted coursework this week.")

      cutoff(@linear, "PS3", @today - 2, kind: "submission", note: "Hand in on Moodle. The outcome is not recorded yet.")
      cutoff(@linear, "PS4 Determinants", @today + 3, kind: "submission", note: "Hand in the worked solutions on Moodle.")
      cutoff(@linear, "Midterm", @today + 10, kind: "exam")
      cutoff(@organic, "Lab report 5", @today + 5, kind: "submission")
      cutoff(@history, "Final exam", @today + 18, kind: "exam")
      resolved(@linear, "PS1", @today - 30, "met")
      resolved(@linear, "PS2", @today - 16, "met")
      resolved(@organic, "Lab report 4", @today - 12, "missed")

      @textbook = Ops::UpsertList.call(actor: "owner", course_id: @linear.id, name: "Textbook sections",
        done_means: "Read the section and answer its printed questions", items: [
          textbook_section("2.1", "Determinants in-text questions"),
          textbook_section("2.2", "Properties of determinants"),
          textbook_section("2.3", "Cramer’s rule")
        ])
      problems = Ops::UpsertList.call(actor: "owner", course_id: @linear.id, name: "Problem sets",
        done_means: "Upload the worked solutions to Moodle", items: [
          { label: "PS4 Determinants Q1–6", title: "Due Wed · Moodle PS4",
            source: "material", source_ref: "Moodle · PS4" }
        ])
      lab = Ops::UpsertList.call(actor: "owner", course_id: @organic.id, name: "Lab reports",
        done_means: "Every figure labelled and the results table complete", items: [
          { label: "Lab report 5: results section and table", title: "Lab manual · report 5",
            source: "material", source_ref: "Lab manual · report 5" }
        ])
      board = Ops::UpsertList.call(actor: "owner", course_id: @software.id, name: "Project board",
        done_means: "Merged to main with the test suite passing", items: [
          { label: "Login flow merged to main, tests passing", title: "GitHub issue #42",
            source: "material", source_ref: "GitHub issue #42" }
        ])

      @today_items = [
        problems.items.first.id,
        @textbook.items.find_by!(label: "2.1 Determinants in-text questions").id,
        lab.items.first.id,
        board.items.first.id
      ]
    end

    def brief(course, text)
      Ops::UpsertCourse.call(actor: "owner", course_id: course.id, brief_md: text)
    end

    def textbook_section(section, title)
      { label: "#{section} #{title}", title: "Textbook §#{section}",
        source: "material", source_ref: "Assigned textbook §#{section}" }
    end

    def cutoff(course, title, date, kind: "task", note: nil)
      Ops::UpsertCommitment.call(actor: "owner", course_id: course.id, title:, due_on: date,
        due_time: "16:00", due_timezone: @owner.timezone, kind:, note:)
    end

    def resolved(course, title, date, outcome)
      commitment = cutoff(course, title, date, kind: "submission")
      Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome:)
    end

    def load_older_history
      courses = [ @linear, @organic, @software, @history ]
      (WEEKLY.length + 1..WEEKLY.length + OLDER_WEEKS * 7).reverse_each do |back|
        date = @today - back
        week = (back - WEEKLY.length - 1) / 7
        if back % 7 == 1
          plan(date, [], decision: "rest")
          next
        end

        planned = BASE_DAY.map { |minutes| (minutes * PLAN[week] / 5.0).round * 5 }
        plan(date, planned, decision: "agree")
        wobble = ((back * 37) % 11 - 5) / 40.0 # ±12%, fixed per day
        studied = planned.each_with_index.map do |minutes, index|
          share = index == 1 ? ORGANIC_MET[week] : MET[week]
          share >= 1 ? minutes + (back % 3) * 5 : (minutes * share * (1 + wobble)).round
        end
        cursor = @day.boundary(date) + 4.hours + (back % 4) * 30.minutes
        courses.zip(studied).each do |course, minutes|
          next unless minutes.positive?

          StudySession.create!(course:, started_at: cursor, ended_at: cursor + minutes.minutes, source: "manual")
          cursor += (minutes + 15).minutes
        end
        ratio = studied.sum.to_f / planned.sum
        bump = back % 5 == 0 ? 1 : 0
        rating = ratio >= 1 ? 4 + bump : (ratio >= 0.8 ? 3 + bump : 3 - (back % 4 == 0 ? 1 : 0))
        Ops::SaveCheckIn.call(actor: "owner", study_date: date, my_rating: rating,
          tomorrow_load: %w[light medium hard][date.cwday % 3], my_words: OLDER_NOTES[back])
      end
    end

    def load_history
      WEEKLY.each_with_index do |bars, index|
        back = WEEKLY.length - index
        date = @today - back
        if bars.nil?
          plan(date, [], decision: "rest")
          next
        end

        plan(date, bars, decision: "agree")
        cursor = @day.boundary(date) + 5.hours
        [ @linear, @organic, @software, @history ].zip(bars).each do |course, minutes|
          next if minutes.zero?

          StudySession.create!(course:, started_at: cursor, ended_at: cursor + minutes.minutes, source: "manual")
          cursor += (minutes + 20).minutes
        end
        check_in(date, GRADES.fetch(back))
      end
    end

    def check_in(date, rating)
      Ops::SaveCheckIn.call(actor: "owner", study_date: date, my_rating: rating,
        tomorrow_load: %w[light medium hard][date.cwday % 3],
        my_words: (rating == 2 ? "The lab report split my afternoon. I kept the problem set and cut studio time." : nil))
    end

    def plan(date, minutes, picks: [], decision: nil, revision: 0, matters_most: :keep, deadlines: {})
      entries = [ @linear, @organic, @software, @history ].zip(minutes).filter_map do |course, target|
        next unless target

        { course_id: course.id, minutes: target,
          commitment_id: deadlines[course] && course.commitments.find_by!(title: deadlines[course]).id }.compact
      end
      Ops::ReplanDay.call(actor: "owner", study_date: date, operation_id: "demo-#{date}-#{revision}",
        expected_revision: revision, entries:, item_ids: picks, decision:, matters_most:)
    end
end
