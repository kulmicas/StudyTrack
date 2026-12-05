# One study day's evening check-in: the owner's answers, the assistant's review turn and the
# follow-up turns sent from the check-in page. Shared by Today and the check-in page.
class CheckInStatus
  THREAD_LIMIT = 30

  attr_reader :date, :check_in

  def initialize(study_day:, date:)
    @study_day = study_day
    @date = date
    @check_in = CheckIn.for_date(date)
  end

  def late? = date < @study_day.date_at
  def checked_in? = check_in.present?

  # The latest review turn for this day (none when the assistant was off).
  def turn
    return @turn if defined?(@turn)

    @turn = self.class.reviews_for(date).last
  end

  def self.on_time_reviewed?(date)
    reviews_for(date).completed.where("COALESCE(json_extract(view_context, '$.late'), 0) = 0").exists?
  end

  def self.reviews_for(date)
    turns_for(date).where("json_extract(view_context, '$.mode') = 'check_in'")
  end

  # :open (no answers yet), :saved (answers saved, the assistant was off), :pending, :failed or :done.
  def state
    if check_in.nil? then :open
    elsif turn.nil? then :saved
    elsif turn.active? && !turn.expired? then :pending
    elsif turn.completed? then :done
    else :failed
    end
  end

  def failure
    return unless state == :failed

    turn.expired? ? "The reply was interrupted." : turn.failure
  end

  # The review turn and the follow-ups, oldest first.
  def thread
    @thread ||= self.class.turns_for(date).reorder(id: :desc).limit(THREAD_LIMIT).to_a.reverse
  end

  def self.turns_for(date)
    AgentTurn.where("json_extract(view_context, '$.check_in_date') = ?", date.iso8601).order(:id)
  end

  # The check-in date a turn belongs to, if any.
  def self.date_of(turn)
    value = turn.view_context["check_in_date"]
    Date.iso8601(value) if value.is_a?(String)
  rescue Date::Error
    nil
  end
end
