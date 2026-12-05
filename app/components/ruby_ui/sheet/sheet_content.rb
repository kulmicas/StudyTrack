# frozen_string_literal: true

module RubyUI
  class SheetContent < Base
    SIDE_CLASS = {
      top: "inset-x-0 top-0 bottom-auto w-auto border-b slide-in-from-top",
      right: "inset-y-0 right-0 left-auto h-dvh border-l slide-in-from-right",
      bottom: "inset-x-0 bottom-0 top-auto w-auto border-t slide-in-from-bottom",
      left: "inset-y-0 left-0 right-auto h-dvh border-r slide-in-from-left"
    }.freeze

    def initialize(side: :right, label: "Sheet", close_label: "Close", close_class: nil, close_media: nil, **attrs)
      @side_classes = SIDE_CLASS.fetch(side)
      @label = label
      @close_label = close_label
      @close_class = close_class
      @close_media = close_media
      super(**attrs)
    end

    def view_template(&block)
      template(data: {ruby_ui__sheet_target: "content"}) do
        dialog(**attrs) do
          close_button
          block&.call
        end
      end
    end

    private

    def default_attrs
      {
        aria_label: @label,
        data: {
          controller: "ruby-ui--sheet-content",
          action: "close->ruby-ui--sheet-content#remove click->ruby-ui--sheet-content#closeOnBackdrop",
          ruby_ui__sheet_content_close_media_value: @close_media
        },
        class: [
          "fixed m-0 max-h-none max-w-full overflow-y-auto overscroll-contain bg-background p-6 shadow-pop open:animate-in duration-base backdrop:bg-background/80 backdrop:backdrop-blur-sm",
          @side_classes
        ]
      }
    end

    def close_button
      button(
        type: "button",
        autofocus: true,
        aria: {label: @close_label},
        class: [
          "absolute end-3 top-5 grid size-11 cursor-pointer place-items-center rounded-sm focus-visible:outline-2",
          @close_class || "focus-visible:outline-ring"
        ],
        data_action: "click->ruby-ui--sheet-content#close"
      ) do
        svg(viewbox: "0 0 24 24", fill: "none", stroke: "currentColor", stroke_width: "2",
          stroke_linecap: "round", class: "size-4", aria_hidden: "true") do |s|
          s.path(d: "m18 6-12 12M6 6l12 12")
        end
      end
    end
  end
end
