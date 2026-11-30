# frozen_string_literal: true

require "metanorma/iso/html"

module Metanorma
  module Ietf
    # HTML format slice for the flavor: the renderer, registered with
    # the harness from ietf/document.rb. Renders iso-style; the IETF
    # root uses the IETF sections plus shared standoc classes.
    module Html
      # The flavor's full theme directory (the iso render-time theme
      # wiring, metanorma-iso#1927): theme.yaml + templates/ under
      # themes/ietf/.
      THEMES_DIR = File.expand_path("themes", __dir__).freeze
      THEME_DIR = File.join(THEMES_DIR, "ietf").freeze

      autoload :Renderer, "#{__dir__}/html/renderer"
    end
  end
end
