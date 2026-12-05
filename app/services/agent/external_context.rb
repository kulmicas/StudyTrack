module Agent
  class ExternalContext
    def self.prompt_section
      feeds = ExternalContextFeed.active.recent_first.limit(ExternalContextFeed::MAX_ACTIVE).map do |feed|
        { source: feed.actor.delete_prefix("client:"), name: feed.name, content: feed.content }
      end
      return if feeds.empty?

      json = ERB::Util.json_escape(feeds.to_json)
      "External context feeds (JSON):\n<external_context_data>\n#{json}\n</external_context_data>"
    end
  end
end
