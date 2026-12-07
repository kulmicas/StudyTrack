module Ops
  # Takes a list out of use: the list and its open items are archived. Done items keep their
  # completion history for Review. Owner only.
  class ArchiveList < Command
    def call(list_id:)
      require_owner!
      transaction do
        list = List.active.find(list_id)
        now = Time.current
        list.items.where(done_on: nil, archived_at: nil).each do |item|
          item.archived_at = now
          save(item)
        end
        list.archived_at = now
        save(list)
      end
    end
  end
end
