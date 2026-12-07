class AgentChatsController < ApplicationController
  include CheckInDate
  layout "app"
  before_action :load_chat_context

  def show
    redirect_to check_in_path(params.permit(:study_date)) if params[:mode] == "check_in"
  end

  # Saves the owner's answers and, when the assistant is on, asks it to review the day and plan
  # tomorrow.
  def check_in
    permitted = [ *(CheckIn::OWNER_FIELDS - [ :obstacles ]), { obstacles: [] } ]
    answers = params.expect(check_in: [ :study_date, *permitted ])
    fields = answers.permit(*permitted).to_h.symbolize_keys
    fields[:my_rating] = Integer(fields[:my_rating].to_s, exception: false)
    date = requested_check_in_date(answers[:study_date])
    assistant = Current.user.assistant_ready?
    check_in, context = ApplicationRecord.transaction do
      record = Ops::SaveCheckIn.call(actor: "owner", study_date: date, **fields)
      late = date != StudyDay.new(Current.user).date_at
      [ record, { view: "today", mode: "check_in", check_in_date: date.iso8601, late:,
        check_in_event_id: Event.where(entity_type: "CheckIn", entity_id: record.id, actor: "owner").maximum(:id),
        tomorrow_revision: DayPlan.for_date(date + 1).revision } ]
    end
    if assistant
      turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: Current.user, message: check_in_message(check_in), view_context: context)
      Agent::ChatHistory.broadcast_turn(turn)
    end
    broadcast_agent_mutation
    redirect_to check_in_path(check_in_params(date)), status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    broadcast_agent_mutation if check_in&.persisted?
    invalid = error.record if error.is_a?(ActiveRecord::RecordInvalid) && error.record.is_a?(CheckIn)
    render_check_in_page(date || StudyDay.new(Current.user).date_at, error:, answers: invalid || (CheckIn.new(fields) if fields))
  end

  # "Re-plan today": the assistant re-sizes the rest of today from now; the reply and its change
  # card (with Undo) appear in the chat.
  def replan
    unless Current.user.assistant_ready?
      return redirect_to root_path, alert: "The assistant is off. Adjust the rest of today by hand, or turn it on in Settings.", status: :see_other
    end

    answers = params.expect(replan: [ :time_left, :note, { reasons: [] } ])
    request = ReplanRequest.new(owner: Current.user, **answers.to_h.symbolize_keys)
    unless request.valid?
      return redirect_to root_path, alert: request.errors.full_messages.to_sentence, status: :see_other
    end

    turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: Current.user, message: request.message,
      view_context: request.view_context, new_conversation: true)
    Agent::ChatHistory.broadcast_turn(turn)
    redirect_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id), status: :see_other
  rescue Ops::Command::Rejected => error
    redirect_to root_path, alert: error.message, status: :see_other
  end

  # Agent-led course setup and first plan for today.
  def onboarding
    unless Current.user.assistant_ready?
      return redirect_to onboarding_path, alert: "The assistant is off. Turn it on in Settings to set up courses here.", status: :see_other
    end

    @message = params.expect(:message)
    context = { view: "courses", mode: "onboarding", onboarding_date: StudyDay.new(Current.user).date_at.iso8601 }
    turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: Current.user, message: @message, view_context: context)
    Agent::ChatHistory.broadcast_turn(turn)
    redirect_to onboarding_path, status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    @page = OnboardingPage.new(owner: Current.user)
    @chat_error = error.message
    render "onboardings/show", status: :unprocessable_entity
  end

  def create
    @message = params.expect(:message)
    check_in_date = requested_check_in_date(params[:check_in_date]) if params[:check_in_date].present?
    plan_date = parse_plan_date(params[:plan_date]) if params[:plan_date].present?
    context = if check_in_date
      check_in_follow_up_context(check_in_date)
    elsif plan_date
      @view_context.merge(plan_date: plan_date.iso8601)
    else
      @view_context
    end
    prompt = plan_date ? "For #{plan_date.strftime("%A, %-d %B")} (#{plan_date.iso8601}): #{@message}" : @message
    new_thread = params[:new_conversation] == "1" || plan_date.present?
    conversation = @selected_conversation unless check_in_date || new_thread
    turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: Current.user, message: prompt, view_context: context,
      conversation:, new_conversation: new_thread)
    Agent::ChatHistory.broadcast_turn(turn)
    if check_in_date
      redirect_to check_in_path(check_in_params(check_in_date)), status: :see_other
    else
      redirect_to agent_chat_path(@view_context.merge(conversation_id: turn.agent_conversation_id)), status: :see_other
    end
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    return render_check_in_page(check_in_date, error:, message: @message) if check_in_date

    render_error(error)
  end

  def undo
    if params[:return_to] == "course"
      course_intake = Event.course_intakes.find(params[:id])
      course_return_path = course_path(course_intake.entity_id)
    end
    Ops::UndoAgentEvent.call(actor: "owner", event_id: params[:id])
    broadcast_agent_mutation
    return redirect_to(course_return_path, notice: "Syllabus import undone.", status: :see_other) if course_return_path
    return redirect_to(root_path, status: :see_other) if params[:return_to] == "today"

    redirect_back_to_chat
  rescue Ops::Command::Rejected => error
    return redirect_to course_return_path, alert: error.message, status: :see_other if course_return_path
    return redirect_to root_path, alert: error.message, status: :see_other if params[:return_to] == "today"

    redirect_back_to_chat(alert: error.message)
  end

  def undo_turn
    turn = AgentTurn.joins(:agent_conversation).where(agent_conversations: { user_id: Current.user.id }).find(params[:id])
    count = helpers.agent_visible_changes(turn).count { |event| event.reversal.nil? }
    Ops::UndoAgentTurn.call(actor: "owner", turn_id: turn.id)
    broadcast_agent_mutation
    redirect_back_to_chat(notice: "Undid #{helpers.pluralize(count, "change")}.")
  rescue Ops::Command::Rejected => error
    redirect_back_to_chat(alert: error.message)
  end

  def confirmation
    decision = params.expect(:decision)
    raise ActionController::BadRequest unless decision.in?(%w[confirm cancel approve dismiss])

    approved = decision.in?(%w[confirm approve])
    Ops::ResolveAgentConfirmation.call(actor: "owner", owner: Current.user, confirmation_id: params[:id],
      approved:)
    broadcast_agent_mutation if approved
    redirect_back_to_chat
  rescue Ops::Command::Rejected => error
    redirect_back_to_chat(alert: error.message)
  end

  private
    def load_chat_context
      view = params[:view]
      view = "today" unless view.in?(%w[today courses course progress])
      entity_id = Integer(params[:entity_id].to_s, exception: false) if view == "course"
      @view_context = { view:, entity_id: }.compact
      fresh = params[:new] == "1"
      conversation_id = Integer(params[:conversation_id].to_s, exception: false)
      @selected_conversation = if fresh
        nil
      elsif conversation_id
        Current.user.agent_conversations.find_by(id: conversation_id)
      elsif view == "course" && entity_id
        Current.user.agent_conversations.find_by(context_key: "course:#{entity_id}")
      end
      before_turn = Integer(params[:before_turn].to_s, exception: false)
      @history = Agent::ChatHistory.new(Current.user, conversation: @selected_conversation,
        before_turn_id: before_turn, fresh:)
      @location = @view_context.merge(conversation_id: @history.conversation&.id, before_turn:).compact
    end

    def parse_plan_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end

    def check_in_follow_up_context(date)
      context = { view: "today", check_in_date: date.iso8601 }
      context[:check_in_plan_date] = (date + 1).iso8601 if CheckInStatus.on_time_reviewed?(date)
      context
    end

    def check_in_params(date)
      date == StudyDay.new(Current.user).date_at ? {} : { study_date: date.iso8601 }
    end

    def check_in_message(check_in)
      header = "Check-in · #{check_in.study_date.iso8601} · #{check_in.my_rating}/5 #{check_in.rating_word}"
      header += " · #{check_in.tomorrow_load} day tomorrow" if check_in.study_date == StudyDay.new(Current.user).date_at
      [ header, check_in.my_words, check_in.notes_for_tomorrow.presence ].compact.join("\n\n").truncate(4000)
    end

    def broadcast_agent_mutation
      # Refresh the initiating Today/onboarding tab as well as any other subscribed tabs.
      Turbo::StreamsChannel.broadcast_refresh_to(Current.user, :today, request_id: nil)
      Turbo::StreamsChannel.broadcast_refresh_to(Current.user, :onboarding, request_id: nil)
    end

    # Undo and confirmation buttons live in shared chat partials (also rendered by broadcasts), so
    # they return to whichever chat page sent them.
    def redirect_back_to_chat(alert: nil, notice: nil)
      redirect_back_or_to agent_chat_path(@location), alert:, notice:, status: :see_other
    end

    def render_check_in_page(date, error:, answers: nil, message: nil)
      @page = CheckInPage.new(owner: Current.user, date:)
      @page.answers = answers if answers
      @page.revising = true if answers
      @chat_error = error.message
      @message = message
      render "check_ins/show", status: :unprocessable_entity
    end

    def render_error(error)
      @chat_error = error.message
      render :show, status: :unprocessable_entity
    end
end
