# frozen_string_literal: true

class Components::Base < Phlex::HTML
  include RubyUI
  # Include any helpers you want to be available across all components
  include Phlex::Rails::Helpers::Routes

  # Lucide icons from UiHelper#icon (vendored SVG), usable as `icon("play", class: "size-4")`.
  register_output_helper :icon

  if Rails.env.development?
    def before_template
      comment { "Before #{self.class.name}" }
      super
    end
  end
end
