# Whether a check-in is waiting for the owner. The check-in is what sets up the next day, so the top bar
# and the sidebar say so on every page from the evening until it is done, and Today leads with it.
class CheckInReminder
  attr_reader :date

  def initialize(owner, now: Time.current)
    @study_day = StudyDay.new(owner)
    @now = now
    @date = @study_day.date_at(now)
  end

  # Tonight's check-in is waiting: not answered, or answered without a reply that planned tomorrow.
  def due? = evening? && state.in?(%i[open failed]) && Course.active.exists?

  def unfinished? = state == :failed

  # The next moment today's page should change by itself, while the evening is still ahead.
  def evening_at = (@study_day.evening_at(date) unless evening?)

  # Yesterday, when it had a plan or study time and was never closed. Tonight's check-in comes first.
  def missed_date
    return if due? || state != :open

    yesterday = date - 1
    yesterday if !CheckIn.exists?(study_date: yesterday) && active_day?(yesterday)
  end

  private
    def evening? = @study_day.evening?(@now)
    def state = @state ||= CheckInStatus.new(study_day: @study_day, date:).state

    def active_day?(day)
      return false if DayPlan.for_date(day).rest?

      interval = @study_day.interval(day)
      Allocation.where(study_date: day).where("minutes > 0").exists? ||
        StudySession.intersecting(interval.begin, interval.end).exists?
    end
end
