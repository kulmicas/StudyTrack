# frozen_string_literal: true

module RubyUI
  class Badge < Base
    SIZES = {
      sm: "px-1.5 py-0.5 text-xs",
      md: "px-2 py-1 text-xs",
      lg: "px-3 py-1 text-sm"
    }

    # StudyTrack tokens only: every pairing meets AA (ink on soft ≥5.3:1).
    COLORS = {
      primary: "text-sidebar-accent-foreground bg-sidebar-accent ring-primary/20",
      secondary: "text-secondary-foreground bg-secondary ring-border",
      outline: "text-foreground bg-card ring-border",
      destructive: "text-destructive-ink bg-destructive/10 ring-destructive/20",
      success: "text-success-ink bg-success/10 ring-success/20",
      warning: "text-warning-ink bg-warning/10 ring-warning/20",
      muted: "text-muted-foreground bg-muted ring-border",
      course_1: "text-course-1-ink bg-course-1-soft ring-course-1/30",
      course_2: "text-course-2-ink bg-course-2-soft ring-course-2/30",
      course_3: "text-course-3-ink bg-course-3-soft ring-course-3/30",
      course_4: "text-course-4-ink bg-course-4-soft ring-course-4/30",
      course_5: "text-course-5-ink bg-course-5-soft ring-course-5/30",
      course_6: "text-course-6-ink bg-course-6-soft ring-course-6/30",
      course_7: "text-course-7-ink bg-course-7-soft ring-course-7/30",
      course_8: "text-course-8-ink bg-course-8-soft ring-course-8/30"
    }

    def initialize(variant: :primary, size: :md, **args)
      @variant = variant
      @size = size
      super(**args)
    end

    def view_template(&)
      span(**attrs, &)
    end

    private

    def default_attrs
      {
        class: ["inline-flex items-center rounded-md font-medium ring-1 ring-inset", SIZES[@size], COLORS[@variant]]
      }
    end
  end
end
