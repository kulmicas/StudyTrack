# How a day's plan turned out: the one verdict every screen, the API and the assistant share.
#
# Time is a course's budget, not its goal. A target is kept when all of its chosen work is done, or
# when its time is spent. Finishing early is success, and extra time on one course never covers
# another. The day is kept when the course that matters most was kept, or every target when none was
# marked. It is judged by the plan as it stands, so an honest re-plan is not a failure. When a re-plan
# gives more time after the chosen work is done, that time decides (Allocation#work_decides).
class PlanResult
  Target = Data.define(:course_id, :minutes, :recorded, :items, :items_done, :work_decides, :matters_most, :commitment) do
    def finished? = work_decides && items.positive? && items_done == items

    def kept? = finished? || spent?

    # A few minutes short still counts: 59 of 60 is not a miss. But never five or more, or the last
    # stretch a re-plan adds would count as done before it is studied.
    def spent? = minutes.positive? && recorded * 10 >= minutes * 9 && minutes - recorded < 5

    # 0.0 to 1.0. Without minutes, the share of chosen work that is done.
    def progress
      return 1.0 if kept?

      minutes.positive? ? recorded.fdiv(minutes) : items_done.fdiv(items)
    end

    def minutes_left = kept? ? 0 : [ minutes - recorded, 0 ].max
    def minutes_covered = kept? ? minutes : [ recorded, minutes ].min
    def items_left = items - items_done
  end

  # One result per study date in `activities` ({ date => DayActivity }).
  def self.for_dates(study_day:, activities:)
    dates = activities.keys
    plans = DayPlan.where(study_date: dates).index_by(&:study_date)
    allocations = Allocation.where(study_date: dates).includes(:commitment).order(:course_id).group_by(&:study_date)
    items = Item.where(id: plans.values.flat_map(&:item_ids)).includes(:commitment, :list).index_by(&:id)
    activities.to_h do |date, activity|
      plan = plans[date]
      chosen = items.values_at(*plan&.item_ids).compact.select { |item| promised?(item, date, study_day) }
      [ date, new(targets: targets(date, plan, allocations.fetch(date, []), chosen, activity, study_day)) ]
    end
  end

  def self.for_date(study_day:, date:, activity:)
    for_dates(study_day:, activities: { date => activity }).fetch(date)
  end

  class << self
    private
      # Unfinished work removed by the end of the day was no longer part of it.
      def promised?(item, date, study_day)
        removed_at = [ item.archived_at, item.list.archived_at ].compact.min
        done_by?(item, date, study_day) || removed_at.nil? || study_day.date_at(removed_at) > date
      end

      def done_by?(item, date, study_day)
        completed = item.completion_date(study_day)
        completed.present? && completed <= date
      end

      def targets(date, plan, allocations, items, activity, study_day)
        rows = allocations.index_by(&:course_id)
        chosen = items.group_by { |item| item.list.course_id }
        (rows.keys | chosen.keys).sort.filter_map do |course_id|
          allocation = rows[course_id]
          work = chosen.fetch(course_id, [])
          next unless allocation&.minutes.to_i.positive? || work.any?

          Target.new(course_id:, minutes: allocation&.minutes.to_i,
            recorded: (activity.seconds_by_course.fetch(course_id, 0) / 60).floor,
            items: work.size, items_done: work.count { |item| done_by?(item, date, study_day) },
            work_decides: allocation.nil? || allocation.work_decides, matters_most: plan&.priority_course_id == course_id,
            commitment: allocation&.commitment || shared_commitment(work))
        end
      end

      # Work chosen for a single deadline already says what the time is for.
      def shared_commitment(items)
        commitments = items.map(&:commitment).uniq
        commitments.first if commitments.one?
      end
  end

  attr_reader :targets

  def initialize(targets:)
    @targets = targets
  end

  def any? = targets.any?
  def target(course_id) = targets.find { |target| target.course_id == course_id }
  def matters_most = targets.find(&:matters_most)
  def complete? = any? && targets.all?(&:kept?)
  def kept? = matters_most ? matters_most.kept? : complete?

  def minutes = targets.sum(&:minutes)
  def minutes_left = targets.sum(&:minutes_left)
  def minutes_covered = targets.sum(&:minutes_covered)

  # 100 only when every target is kept.
  def percent
    return unless any?
    return 100 if complete?

    share = minutes.positive? ? minutes_covered.fdiv(minutes) : targets.sum(&:progress) / targets.size
    [ (100 * share).floor, 99 ].min
  end
end
