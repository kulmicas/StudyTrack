# Parses the study day a check-in is for: today by default, or a past study day as YYYY-MM-DD.
module CheckInDate
  private
    def requested_check_in_date(value)
      today = StudyDay.new(Current.user).date_at
      return today if value.blank?
      raise ActionController::BadRequest unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      date = Date.iso8601(value)
      raise ActionController::BadRequest if date > today

      date
    rescue Date::Error
      raise ActionController::BadRequest
    end
end
