# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  /\Acontent\z/,
  :ai_provider, :ai_model, :ai_replan_model, :ai_setup_model, :my_words, :notes_for_tomorrow, :what_now_note, :avoid, :intake_text, /\Amessage\z/, :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]
