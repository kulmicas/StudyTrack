module Ops
  class Command
    class Rejected < StandardError; end

    SENSITIVE_ATTRIBUTE = /token|secret|key|digest/i

    def self.call(actor:, **arguments)
      new(actor).call(**arguments)
    end

    def initialize(actor)
      raise ArgumentError, "An actor is required" unless actor.is_a?(String) &&
        actor.match?(/\A(?:owner|agent:[^\s]+|client:[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})\z/)

      @actor = actor
      @role = actor.split(":", 2).first
    end

    private
      def transaction(&block)
        # Rails' SQLite adapter begins write transactions with BEGIN IMMEDIATE.
        # Acquire the write lock before reading the state the command validates.
        ApplicationRecord.transaction(requires_new: true, &block)
      end

      def confirm_drop!(outcome, confirmed:)
        return unless outcome.to_s == "dropped"
        return if owner_or_client? || confirmed == true

        raise Rejected, "Dropping a commitment requires owner confirmation."
      end

      def audit(record, before:, after:, reverts_event: nil)
        before = serialize(record, before)
        after = serialize(record, after)
        return if before == after

        Event.create!(
          actor: @actor, op: self.class.name.demodulize.underscore,
          entity_type: record.class.name, entity_id: record.id,
          before: before, after: after,
          agent_turn: Current.agent_turn, reverts_event: reverts_event,
          operation_id: @operation_id, operation_data: @operation_data
        )
      end

      def serialize(record, attributes)
        attributes&.except(*sensitive_attributes(record))&.transform_values do |value|
          case value
          when Time, ActiveSupport::TimeWithZone then value.iso8601(6)
          else value
          end
        end
      end

      def snapshot(record)
        record.attributes.except("created_at", "updated_at", *sensitive_attributes(record))
      end

      # Never persist credentials or encrypted values in the audit trail.
      # Encrypted attributes are declared by the model; the pattern also
      # catches tokens, secrets, keys, and digests on other records.
      def sensitive_attributes(record)
        encrypted = record.class.respond_to?(:encrypted_attributes) ? Array(record.class.encrypted_attributes) : []
        (encrypted.map(&:to_s) + record.attribute_names.grep(SENSITIVE_ATTRIBUTE)).uniq
      end

      # The actor's role, read once from "owner", "agent:<model>" or "client:<name>".
      def owner? = @role == "owner"
      def agent? = @role == "agent"
      def client? = @role == "client"

      def require_owner!
        raise Rejected, "This action requires the owner." unless owner?
      end

      def require_owner_or_client!
        raise Rejected, "This action requires the owner or an integration." unless owner_or_client?
      end

      # Integrations act for the owner with the scopes the owner granted them.
      def owner_or_client?
        owner? || client?
      end

      def save(record, reverts_event: nil)
        before = snapshot(record).merge(record.changes.transform_values(&:first))
        before = nil if record.new_record?
        record.save!
        audit(record, before: before, after: snapshot(record), reverts_event: reverts_event)
        record
      end

      def delete(record, reverts_event: nil)
        before = snapshot(record)
        record.destroy!
        audit(record, before: before, after: nil, reverts_event: reverts_event)
      end
  end
end
