module Ops
  class UpdateTour < Command
    def call(owner:, dismissed:)
      require_owner!
      transaction do
        owner.reload
        owner.tour_dismissed_at = dismissed ? Time.current : nil
        owner.save!
      end
      owner
    end
  end
end
