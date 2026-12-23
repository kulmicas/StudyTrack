module ShellHelper
  def shell_courses(owner, now: Time.current)
    study_day = StudyDay.new(owner)
    # A due date in any IANA zone can extend past midnight UTC. SQL narrows the
    # candidates, then Commitment resolves the actual cutoff and the display date.
    candidates = Commitment.upcoming.unscope(:order).where(due_on: (now.getutc.to_date - 2)..)
      .select(:id, :course_id, :title, :due_on, :due_time, :due_timezone)
    rows = Course.active.order(:id)
      .joins("LEFT JOIN (#{candidates.to_sql}) AS deadlines ON deadlines.course_id = courses.id")
      .pluck("courses.id", "courses.name", "courses.color", "deadlines.id", "deadlines.title",
        "deadlines.due_on", "deadlines.due_time", "deadlines.due_timezone")

    rows.group_by(&:first).map do |id, course_rows|
      _, name, color = course_rows.first
      next_deadline = course_rows.filter_map do |_, _, _, deadline_id, title, due_on, due_time, due_timezone|
        next unless deadline_id

        deadline = Commitment.new(id: deadline_id, title:, due_on:, due_time:, due_timezone:)
        cutoff = deadline.cutoff(study_day)
        [ cutoff, deadline_id, deadline ] if cutoff > now
      end.min&.last

      { id:, name:, color:, deadline: next_deadline&.title,
        days_left: next_deadline&.display_days_left(study_day, now:) }
    end
  end

  # The sidebar's palette, built from the rows shell_courses already loaded (no extra query). It
  # matches the pages' CoursePalette.new because both key on the active courses by id.
  def shell_palette(courses)
    @shell_palette ||= CoursePalette.new(courses.map { |course| CoursePalette::Entry.new(course.fetch(:id), course.fetch(:color)) })
  end

  # A check-in is waiting, so every page but the check-in itself says so.
  def shell_check_in_due?
    return @shell_check_in_due if defined?(@shell_check_in_due)

    @shell_check_in_due = CheckInReminder.new(Current.user).due?
  end

  def shell_nav_class(current, inactive:)
    [
      "flex min-w-0 items-center rounded-sm focus-visible:outline-2 focus-visible:-outline-offset-2",
      current ? "bg-sidebar-accent text-sidebar-accent-foreground focus-visible:outline-sidebar" :
        [ inactive, "hover:bg-sidebar-raised hover:text-sidebar-foreground focus-visible:outline-sidebar-ring" ]
    ]
  end
end
