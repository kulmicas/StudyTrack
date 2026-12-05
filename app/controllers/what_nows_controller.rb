class WhatNowsController < ApplicationController
  rate_limit to: 20, within: 1.minute, only: :create, with: -> {
    respond_to do |format|
      format.json { render json: { error: "Too many requests. Wait a moment and try again." }, status: :too_many_requests }
      format.html { render plain: "Too many requests. Wait a moment and try again.", status: :too_many_requests }
    end
  }

  def create
    result = Agent::WhatNow.new(Current.user).call(
      minutes: params[:minutes],
      note: params[:what_now_note],
      avoid: params[:avoid]
    )

    respond_to do |format|
      format.json do
        if result.ok?
          render json: { text: result.text }, status: :ok
        else
          render json: { error: result.error }, status: :service_unavailable
        end
      end
      format.html do
        if result.ok?
          render plain: result.text, status: :ok
        else
          render plain: result.error, status: :service_unavailable
        end
      end
    end
  end
end
