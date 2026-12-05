class ProgressController < ApplicationController
  layout "app"

  def show
    @overview = ReviewOverview.new(Current.user)
  end
end
