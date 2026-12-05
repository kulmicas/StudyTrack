module Ops
  class SetupOwner < Command
    def call(owner_attributes:, courses: [], require_assistant: false)
      ai = ConfigureAi.checked_attributes(
        provider: owner_attributes.fetch(:ai_provider, nil),
        model: owner_attributes.fetch(:ai_model, nil),
        key: owner_attributes.fetch(:ai_api_key, nil).to_s.strip,
        required: require_assistant
      )
      transaction do
        raise Rejected, "StudyTrack is already set up." if User.exists?

        owner = User.create!(owner_attributes.slice(:timezone, :rollover_hour).merge(ai, id: 1))
        audit(owner, before: nil, after: owner.slice(:id, :timezone, :rollover_hour))
        courses.each { |course| UpsertCourse.call(actor: @actor, **course) }
        owner
      end
    end
  end
end
