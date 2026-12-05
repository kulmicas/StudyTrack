module Ops
  class UpsertExternalContextFeed < Command
    def call(name:, content:, ttl_seconds:)
      raise Rejected, "Only an integration client can push context." unless @actor.start_with?("client:")
      unless name.is_a?(String) && name.match?(ExternalContextFeed::NAME_FORMAT)
        raise Rejected, "Feed names must start with a lowercase letter or digit and use at most 48 lowercase letters, digits or hyphens."
      end
      unless content.is_a?(String) && content.valid_encoding? && content.bytesize <= ExternalContextFeed::MAX_BYTES && content.present?
        raise Rejected, "Feed content must be text of at most #{ExternalContextFeed::MAX_BYTES} UTF-8 bytes."
      end
      unless ttl_seconds.is_a?(Integer) && ExternalContextFeed::TTL_RANGE.cover?(ttl_seconds)
        raise Rejected, "Feed lifetime must be an integer from 60 to 604800 seconds."
      end

      transaction do
        now = Time.current
        feed = ExternalContextFeed.find_or_initialize_by(actor: @actor, name:)
        active = ExternalContextFeed.active(now).where.not(id: feed.id)
        if active.count >= ExternalContextFeed::MAX_ACTIVE
          raise Rejected, "You can keep up to #{ExternalContextFeed::MAX_ACTIVE} active context feeds."
        end

        ExternalContextFeed.expired(now).where.not(id: feed.id).find_each { |expired_feed| delete(expired_feed) }
        feed.assign_attributes(content:, expires_at: now + ttl_seconds)
        save(feed)
      end
    end

    private
      # Feed text expires. Keep a change fingerprint in the permanent event log.
      def serialize(record, attributes)
        state = super
        if state && (content = state.delete("content"))
          state["content_sha256"] = Digest::SHA256.hexdigest(content)
        end
        state
      end
  end
end
