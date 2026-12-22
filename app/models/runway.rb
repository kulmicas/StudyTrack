# What stands between now and a deadline: the linked work still open and the pace it needs. Built from
# the work and the days left, never from how much was studied before.
class Runway
  # items: coursework linked to the commitment. The hand-in itself isn't work on the way to it.
  def self.for(commitment, items:, days_left:)
    items = items.reject(&:completion_via_commitment?)
    new(total: items.size, done: items.count(&:done?), days_left:) if items.any?
  end

  attr_reader :total, :done

  def initialize(total:, done:, days_left:)
    @total, @done, @days_left = total, done, days_left
  end

  def open = total - done
  def per_day = open.fdiv([ @days_left, 1 ].max).ceil
end
