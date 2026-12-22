class CourseIntakesController < ApplicationController
  layout "app"
  before_action :load_course

  def show
  end

  def create
    if params.key?(:preview_token)
      apply
    else
      preview
    end
  end

  private
    def load_course
      @course = Course.active.find(params[:id])
    end

    def preview
      text = params[:intake_text]
      @intake_text = text if text.is_a?(String)
      return render_error("Turn on the assistant in Settings to preview a syllabus.") unless Current.user.assistant_ready?

      @proposal = Agent::CourseIntake.new(Current.user, @course).parse(text: @intake_text)
      return render_error(@proposal.error) unless @proposal.ok?

      if @proposal.commitments.size > Ops::ApplyCourseIntake::MAX_COMMITMENTS ||
          @proposal.items.size > Ops::ApplyCourseIntake::MAX_ITEMS
        @proposal = nil
        return render_error("This excerpt has too many entries. Paste a shorter section and try again.")
      end

      if new_entries?(@proposal)
        @preview_token = preview_verifier.generate({
          operation_id: SecureRandom.uuid, commitments: @proposal.commitments, items: @proposal.items,
          source_text: @intake_text
        }, purpose: preview_purpose, expires_in: 30.minutes)
      end

      render :show
    end

    def apply
      token = params[:preview_token]
      proposal = preview_verifier.verified(token, purpose: preview_purpose) if token.is_a?(String)
      return render_error("This preview has expired or is invalid. Paste the text to preview it again.") unless proposal

      @intake_text = proposal.fetch("source_text")
      Ops::ApplyCourseIntake.call(actor: "owner", course_id: @course.id, **proposal.symbolize_keys)
      broadcast_today
      redirect_to course_path(@course), notice: "Syllabus imported.", status: :see_other
    rescue Ops::Command::Rejected => error
      render_error(error.message)
    end

    def new_entries?(proposal)
      labels = @course.coursework_labels
      proposal.commitments.any? { |entry| @course.commitments.matching(title: entry[:title], due_on: entry[:due_on]).nil? } ||
        proposal.items.any? { |entry| labels.exclude?(Item.comparable_label(entry[:label])) }
    end

    def preview_verifier
      Rails.application.message_verifier("course-intake-preview")
    end

    def preview_purpose
      "owner:#{Current.user.id}:course:#{@course.id}"
    end

    def render_error(message)
      @intake_error = message
      render :show, status: :unprocessable_entity
    end
end
