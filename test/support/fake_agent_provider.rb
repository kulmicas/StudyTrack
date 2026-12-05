module FakeAgentProvider
  class Adapter < Faraday::Adapter
    def call(env)
      super
      handler = Thread.current[:fake_agent_provider]
      raise "Unexpected provider request" unless handler

      status, body = handler.call(JSON.parse(env.body), env.request_headers)
      if body.is_a?(Array)
        body.each_with_index do |chunk, index|
          env.request.on_data.call("data: #{chunk.to_json}\n\n", index + 1, env)
        end
        env.request.on_data.call("data: [DONE]\n\n", body.length + 1, env)
        save_response(env, status, "", { "Content-Type" => "text/event-stream" })
      else
        save_response(env, status, body.to_json, { "Content-Type" => "application/json" })
      end
      @app.call(env)
    end
  end

  Faraday::Adapter.register_middleware studytrack_fake: -> { Adapter }

  def with_fake_provider(handler)
    previous = RubyLLM.config.faraday_adapter
    RubyLLM.config.faraday_adapter = :studytrack_fake
    Thread.current[:fake_agent_provider] = handler
    yield
  ensure
    Thread.current[:fake_agent_provider] = nil
    RubyLLM.config.faraday_adapter = previous
  end

  def validation_reply
    [ 200, { id: "fake", choices: [ { message: { role: "assistant", content: "OK" }, finish_reason: "stop" } ] } ]
  end
end
