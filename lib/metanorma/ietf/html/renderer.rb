# frozen_string_literal: true

module Metanorma
  module Ietf
    # HTML format slice for the flavor: the renderer, registered with
    # the harness from ietf/document.rb. Renders through the shared
    # StandardRenderer; the IETF root uses the IETF sections plus
    # shared standoc classes.
    module Html
      class Renderer < Metanorma::Html::StandardRenderer
        register_render "Metanorma::Ietf::Document::Root",
                        :render_standard_document
        register_render "Metanorma::Ietf::Document::Sections::IetfSections",
                        :render_sections
        register_render "Metanorma::Ietf::Document::Sections::IetfAnnexSection",
                        :render_annex_section
        register_render "Metanorma::Standoc::Document::Sections::Preface",
                        :render_preface
        register_render "Metanorma::Standoc::Document::Sections::ClauseSection",
                        :render_standard_section
        register_render "Metanorma::Standoc::Document::Sections::AnnexSection",
                        :render_annex_section
        register_render "Metanorma::Standoc::Document::Sections::ContentSection",
                        :render_standard_section
        register_render "Metanorma::Standoc::Document::Sections::TermsSection",
                        :render_terms_section
        register_render "Metanorma::Standoc::Document::Sections::BibliographySection",
                        :render_bibliography
        register_render "Metanorma::Standoc::Document::Sections::DefinitionSection",
                        :render_standard_section

        # The flavor's own theme resolution: THEME_DIR lives in the
        # parent namespace file (html.rb). An explicit `theme:` passed
        # to Generator.generate still wins.
        def resolve_theme
          return load_theme_override(@theme_override) if @theme_override

          Metanorma::Html::Theme.from_theme_dir(THEME_DIR)
        end

        def render_sections(sections, **_opts)
          children = collect_ordered_children(sections)
          parts = []
          children.each do |node|
            next if node.is_a?(String)
            next if is_title_element?(node, sections)

            parts << (render(node, level: 1) || "")
          end
          parts.join
        end

        # RFC documents carry an RFC header (stream, category, date,
        # docidentifier, authors) instead of an ISO standards cover.
        def render_coverpage(doc)
          bibdata = doc.bibdata
          return "" unless bibdata

          render_liquid("_rfc_cover.html.liquid", {
                          "stream" => "Internet Engineering Task Force (IETF)",
                          "category" => cover_doctype_value(bibdata).to_s,
                          "date" => rfc_date(bibdata).to_s,
                          "docid" => rfc_docid(bibdata).to_s,
                          "title" => extract_display_title(bibdata).to_s,
                          "authors" => rfc_authors(bibdata),
                        })
        end

        private

        def rfc_docid(bibdata)
          ids = safe_attr(bibdata, :docidentifier)
          return "" unless ids.respond_to?(:each)

          primary = ids.find do |id|
            id.respond_to?(:type) && id.type.to_s.casecmp("rfc").zero?
          end || ids.first
          return "" unless primary

          text_value(primary)
        end

        def rfc_date(bibdata)
          dates = Array(bibdata.respond_to?(:date) ? bibdata.date : nil)
          date = dates.find do |d|
            %w[published circulated].include?(d.type.to_s)
          end || dates.first
          return "" unless date

          raw = safe_attr(date, :at)
          raw = safe_attr(date, :on) if raw.nil?
          raw = safe_attr(date, :from) if raw.nil?
          cover_date_text(raw).to_s
        end

        def rfc_authors(bibdata)
          contributors = safe_attr(bibdata, :contributor)
          return [] unless contributors.respond_to?(:map)

          contributors.filter_map do |c|
            name = c.respond_to?(:person) ? c.person&.name : nil
            if name
              complete_name_text(name)
            elsif c.respond_to?(:organization) && c.organization&.name
              org_name_text(c.organization.name)
            end
          end.reject(&:empty?)
        end

        def complete_name_text(name)
          complete = text_value(safe_attr(name, :completename))
          complete = text_value(safe_attr(name, :complete_name)) if complete.empty?
          return complete unless complete.empty?

          forenames = Array(safe_attr(name, :forename)).map { |f| text_value(f) }
          [*forenames, text_value(safe_attr(name, :surname))]
            .reject(&:empty?).join(" ")
        end

        def org_name_text(names)
          Array(names).filter_map do |n|
            text = text_value(n)
            text unless text.empty?
          end.first.to_s
        end

        def text_value(value)
          return "" if value.nil?
          return value if value.is_a?(String)
          return value.content.to_s if value.respond_to?(:content)

          value.to_s
        end
      end
    end
  end
end
