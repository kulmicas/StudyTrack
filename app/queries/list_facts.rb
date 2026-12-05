class ListFacts
  WINDOW_DAYS = 14

  attr_reader :list, :today

  def initialize(list:, today:, items: nil)
    @list = list
    @today = today
    @items = items
  end

  def items
    @items ||= list.items.where(archived_at: nil).to_a
  end

  def done_count
    items.count(&:done?)
  end

  def total_count
    items.size
  end

  def remaining_count
    total_count - done_count
  end

  # A hash of every day in the window, including days with no completions.
  def done_last_14_days
    from = today - (WINDOW_DAYS - 1)
    counts = Hash.new(0)
    items.each do |item|
      counts[item.done_on] += 1 if item.done_on && (from..today).cover?(item.done_on)
    end
    (from..today).to_h { |date| [ date, counts[date] ] }
  end

  # Minutes-like pace for a list with a soft target. nil when there is no target.
  def needed_per_day
    return nil unless list.target_on
    return 0.0 if remaining_count.zero?

    days_left = [ (list.target_on - today).to_i + 1, 1 ].max
    remaining_count.fdiv(days_left)
  end

  def next_due
    items.select { |item| !item.done? && item.due_on && item.due_on >= today }
      .min_by { |item| [ item.due_on, item.position, item.id ] }
  end

  def slipped
    items.select { |item| !item.done? && item.planned_on && item.planned_on < today }
      .sort_by { |item| [ item.planned_on, item.position, item.id ] }
  end
end
