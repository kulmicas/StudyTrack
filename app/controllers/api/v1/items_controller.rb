module Api
  module V1
    # Take one coursework item out of its list. Add or edit items through their list.
    class ItemsController < BaseController
      before_action -> { require_scope!("coursework:write") }

      def destroy
        cursor = expected_event_id or return
        key = idempotency_key or return

        idempotent_write(key) do
          item = Item.find(path_id)
          check_expected_event!(cursor, [ "Item", item.id ])
          Ops::ArchiveItem.call(actor: integration_actor, item_id: item.id)
          [ 200, write_response("archived", { "type" => "item", "id" => item.id }) ]
        end
      end
    end
  end
end
