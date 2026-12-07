module Api
  module V1
    # A rich read-only brief for a personal agent (Muse or any other): today, courses, a daily
    # series, trends, check-ins, commitments, coursework, preferences and external feeds.
    class AgentContextsController < BaseController
      before_action -> { require_scope!("read") }

      def show
        context = build_context
        return unless context

        render json: context.as_json
      end

      def markdown
        context = build_context
        return unless context

        render plain: context.to_markdown, content_type: "text/markdown; charset=utf-8"
      end

      private
        def build_context
          AgentContext.new(Current.user.reload, days: AgentContext.parse_days(params[:days]),
            sections: AgentContext.parse_sections(params[:include]))
        rescue AgentContext::InvalidParameter => error
          render_error("invalid_request", error.message, status: :bad_request)
          nil
        end
    end
  end
end
