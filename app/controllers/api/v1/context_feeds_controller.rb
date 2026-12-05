module Api
  module V1
    class ContextFeedsController < BaseController
      before_action -> { require_scope!("context:write") }

      def update
        body = request.request_parameters
        feed = Ops::UpsertExternalContextFeed.call(actor: integration_actor, name: request.path_parameters[:name],
          content: body["content"], ttl_seconds: body["ttl_seconds"])
        render json: { name: feed.name, content: feed.content, expires_at: feed.expires_at.iso8601(6) }
      rescue Ops::Command::Rejected => error
        render_error("invalid_context_feed", error.message, status: :unprocessable_entity)
      end
    end
  end
end
