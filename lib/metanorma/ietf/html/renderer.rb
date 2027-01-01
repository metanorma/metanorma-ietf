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
                          "category" =>
                            cover_date_text(cover_doctype_value(bibdata)).to_s,
                          "date" => rfc_date(bibdata).to_s,
                          "docid" => rfc_docid(bibdata).to_s,
                          "title" => extract_display_title(bibdata).to_s,
                          "authors" => rfc_authors(bibdata),
                        })
        end

        private

        def rfc_docid(bibdata)
          ids = to_array(bibdata.docidentifier).compact
          primary = ids.find { |id| id.type.to_s.casecmp("rfc").zero? } ||
            ids.first
          primary&.content.to_s
        end

        def rfc_date(bibdata)
          dates = to_array(bibdata.date).compact
          date = dates.find do |d|
            %w[published circulated].include?(d.type.to_s)
          end || dates.first
          return "" unless date

          raw = date.at || date.from || date.text
          raw.to_s
        end

        def rfc_authors(bibdata)
          to_array(bibdata.contributor).filter_map do |c|
            if (name = c.person&.name)
              complete_name_text(name)
            elsif c.organization&.name
              org_name_text(c.organization.name)
            end
          end.reject(&:empty?)
        end

        def complete_name_text(name)
          complete = name.completename&.content.to_s
          return complete unless complete.empty?

          forenames = to_array(name.forename).map { |f| f.content.to_s }
          [*forenames, name.surname&.content.to_s]
            .reject(&:empty?).join(" ")
        end

        def org_name_text(names)
          to_array(names).filter_map do |n|
            text = n.content.to_s
            text unless text.empty?
          end.first.to_s
        end

        def to_array(val)
          return [] if val.nil?

          val.is_a?(Array) ? val : [val]
        end
      end
    end
  end
end
