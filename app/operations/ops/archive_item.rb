module Ops
  # Takes one coursework item out of its list. A finished item keeps its completion history.
  class ArchiveItem < Command
    def call(item_id:)
      require_owner_or_client!
      transaction do
        item = Item.find(item_id)
        raise Rejected, "This item is already archived." if item.archived_at

        item.archived_at = Time.current
        save(item)
      end
    end
  end
end
