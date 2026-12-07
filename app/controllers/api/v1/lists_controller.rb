module Api
  module V1
    # Coursework lists and their items. Items are matched by label: sending an item with an existing
    # label updates it, a new label adds it, and items you leave out stay as they are.
    class ListsController < BaseController
      before_action -> { require_scope!("read") }, only: :show
      before_action -> { require_scope!("coursework:write") }, except: :show

      FIELDS = { name: :string, done_means: :text, target_on: :nullable_date, display: :string, items: :array }.freeze
      ITEM_FIELDS = { "label" => :string, "title" => :text, "group_label" => :text, "due_on" => :nullable_date,
        "note" => :text, "commitment_id" => :nullable_integer, "position" => :integer }.freeze
      MAX_ITEMS = 200

      def show
        render json: { "list" => list_data(List.find(path_id)), "event_id" => Event.maximum(:id) || 0 }
      end

      def create
        fields = list_fields(body_fields(FIELDS.merge(course_id: :integer)))
        require_fields!(fields, :course_id, :name)
        key = idempotency_key or return

        idempotent_write(key) do
          list = Ops::UpsertList.call(actor: integration_actor, merge_items: true, **fields)
          [ 201, write_response("list", list_data(list.reload)) ]
        end
      end

      def update
        cursor = expected_event_id or return
        fields = list_fields(body_fields(FIELDS))
        key = idempotency_key or return

        idempotent_write(key) do
          list = List.active.find(path_id)
          check_expected_event!(cursor, [ "List", list.id ])
          list = Ops::UpsertList.call(actor: integration_actor, course_id: list.course_id, list_id: list.id,
            merge_items: true, **fields)
          [ 200, write_response("list", list_data(list.reload)) ]
        end
      end

      def destroy
        cursor = expected_event_id or return
        key = idempotency_key or return

        idempotent_write(key) do
          list = List.active.find(path_id)
          check_expected_event!(cursor, [ "List", list.id ])
          Ops::ArchiveList.call(actor: integration_actor, list_id: list.id)
          [ 200, write_response("archived", { "type" => "list", "id" => list.id }) ]
        end
      end

      private
        def list_fields(fields)
          return fields unless fields.key?(:items)

          items = fields[:items]
          raise InvalidField, "items must have at most #{MAX_ITEMS} entries." if items.size > MAX_ITEMS
          fields[:items] = items.map.with_index do |entry, index|
            raise InvalidField, "items[#{index}] must be an object with a label." unless entry.is_a?(Hash) && entry["label"].is_a?(String)

            unknown = entry.keys - ITEM_FIELDS.keys
            raise InvalidField, "items[#{index}] has unknown fields: #{unknown.join(', ')}." if unknown.any?
            entry.to_h { |name, value| [ name.to_sym, cast_field("items[#{index}].#{name}", ITEM_FIELDS.fetch(name), value) ] }
          end
          fields
        end
    end
  end
end
