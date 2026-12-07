module Api
  module V1
    # The agent guide and the OpenAPI contract, served by the running instance so an agent always
    # reads the version it is talking to. Any valid token may read them.
    class GuidesController < BaseController
      GUIDE = Rails.root.join("docs/integrations/muse/SKILL.md")
      OPENAPI = Rails.root.join("docs/integrations/studytrack-client/references/openapi.yaml")
      # Relative links in the guide point into the repository; served, they point at this API.
      LINKS = { "](../studytrack-client/references/openapi.yaml)" => "](/api/v1/openapi.yaml)" }.freeze

      def agent
        guide = LINKS.reduce(GUIDE.read) { |text, (from, to)| text.gsub(from, to) }
        render plain: guide, content_type: "text/markdown; charset=utf-8"
      end

      def openapi
        render plain: OPENAPI.read, content_type: "application/yaml; charset=utf-8"
      end
    end
  end
end
