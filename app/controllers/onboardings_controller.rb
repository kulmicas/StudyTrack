class OnboardingsController < ApplicationController
  layout "app"

  def show
    @page = OnboardingPage.new(owner: Current.user)
  end
end
