class TodayController < ApplicationController
  layout "app"

  def show
    @study_day = StudyDay.new(Current.user)
    @now = Time.current
    @date = @study_day.date_at(@now)
    @plan = DayPlan.for_date(@date)
    @rollover = @study_day.boundary(@date + 1)
    @allocations = Allocation.where(study_date: @date).includes(:course).order(:id)
    @running = StudySession.running.includes(:course).first
    @activity = DayActivity.new(study_day: @study_day, date: @date, now: @now)
    @other_courses = Course.active.where.not(id: @allocations.select(:course_id)).order(:name)

    planned = Item.where(planned_on: @date, archived_at: nil).joins(:list)
      .where(lists: { archived_at: nil }).includes(:commitment, list: :course).order(:position, :id)
    @planned_items = planned.group_by { |item| item.list.course_id }
    @done_outside_plan = Item.where(done_on: @date, archived_at: nil)
      .where("planned_on IS NULL OR planned_on != ?", @date).joins(:list)
      .where(lists: { archived_at: nil }).includes(:commitment, list: :course).order(:id)

    commitments = Commitment.where(course: Course.active).includes(:course)
    today = @study_day.interval(@date)
    # Resolved today acknowledges what the owner just ticked off. Past deadlines entered today with
    # their outcome (an import or migration) are history, not news, so they stay off the card.
    resolved = commitments.where(resolved_at: today).order(resolved_at: :desc).to_a
      .reject { |commitment| today.cover?(commitment.created_at) && commitment.cutoff(@study_day) <= commitment.created_at }
    @resolved = resolved.first(5)
    overdue, upcoming = commitments.upcoming.by_cutoff(@study_day).partition { |commitment| commitment.overdue?(@study_day, now: @now) }
    # One row, where unanswered past deadlines never crowd out what is still ahead.
    @overdue = overdue.last([ 2, 5 - upcoming.size ].max)
    @overdue_hidden = overdue.size - @overdue.size
    @upcoming = upcoming.first(5 - @overdue.size)
    @commitment_work = Item.where(commitment_id: @upcoming.map(&:id), archived_at: nil).includes(:commitment)
      .joins(:list).merge(List.active).group_by(&:commitment_id)
    load_check_in
    @courses = Course.active.order(:name)
    course_ids = @courses.map(&:id)
    @needs_course_setup = course_ids.empty? || (
      !Commitment.where(course_id: course_ids).exists? &&
      !Item.open.joins(:list).merge(List.active).where(lists: { course_id: course_ids }).exists?
    )
    @dashboard = TodayDashboard.new(study_day: @study_day, date: @date, now: @now, activity: @activity,
      allocations: @allocations.to_a, plan: @plan, running: @running, check_in_state: @check_in_state,
      evening: @evening, has_courses: course_ids.any?)
    @show_tour = params[:tour] == "1" || (Current.user.tour_dismissed_at.nil? && course_ids.any?)
  end

  private
    def load_check_in
      local = @study_day.timezone.to_local(@now)
      status = CheckInStatus.new(study_day: @study_day, date: @date)
      @check_in = status.check_in
      @check_in_state = status.state
      # Evening: from 18:00, or past midnight before the rollover.
      @evening = local.hour >= 18 || local.to_date > @date
      tomorrow = Allocation.where(study_date: @date + 1)
      @tomorrow_allocations = tomorrow.includes(:course).order(:course_id)
      @tomorrow = { minutes: tomorrow.sum(:minutes), courses: tomorrow.where("minutes > 0").count,
        state: DayPlan.for_date(@date + 1).state }
    end
end
