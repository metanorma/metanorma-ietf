# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      module RfcV3ToIetf
        # Transforms RFC XML v3 root attributes into the Relaton IETF
        # bibliographic item (bibdata).
        module MetadataTransformer
          def build_bibdata
            bibdata = ::Relaton::Ietf::ItemData.new(type: "standard")
            set_docnumber(bibdata)
            set_docidentifier(bibdata)
            set_title(bibdata)
            set_language(bibdata)
            set_dates(bibdata)
            set_relations(bibdata)
            set_contributors(bibdata)
            set_workgroups(bibdata)
            set_ext(bibdata)
            bibdata
          end

          def set_docnumber(bibdata)
            number = rfc.number || rfc.doc_name
            bibdata.docnumber = number.to_s if number && !number.to_s.empty?
          end

          def set_docidentifier(bibdata)
            ids = []

            if rfc.doc_name && !rfc.doc_name.to_s.empty?
              ids << ::Relaton::Bib::Docidentifier.new(
                type: "IETF",
                content: rfc.doc_name.to_s,
              )
            end

            if rfc.number && !rfc.number.to_s.empty?
              ids << ::Relaton::Bib::Docidentifier.new(
                type: "IETF",
                content: "RFC #{rfc.number}",
              )
            end

            bibdata.docidentifier = ids unless ids.empty?
          end

          def set_title(bibdata)
            front = rfc.front
            return unless front && front.title

            title_text = extract_rfc_text(front.title)
            return if title_text.empty?

            titles = [
              ::Relaton::Bib::Title.new(type: "main", content: title_text),
            ]

            if front.title.abbrev && !front.title.abbrev.to_s.empty?
              titles << ::Relaton::Bib::Title.new(
                type: "abbrev",
                content: front.title.abbrev.to_s,
              )
            end

            bibdata.title = titles
          end

          def set_language(bibdata)
            lang = rfc.lang
            lang = "en" if lang.nil? || lang.to_s.empty?
            bibdata.language = [lang.to_s]
          end

          def set_dates(bibdata)
            front = rfc.front
            return unless front && front.date

            date = front.date
            on = build_date_on(date)
            return unless on

            bibdata.date = [
              ::Relaton::Bib::Date.new(type: "published", at: on),
            ]
          end

          def build_date_on(date)
            year = date.year
            return nil unless year && !year.to_s.empty?

            month = date_month_to_num(date.month)
            day = (date.day || "01").to_s.rjust(2, "0")
            month = month.rjust(2, "0")

            "#{year}-#{month}-#{day}"
          end

          MONTHS = {
            "January" => "01", "February" => "02", "March" => "03",
            "April" => "04", "May" => "05", "June" => "06",
            "July" => "07", "August" => "08", "September" => "09",
            "October" => "10", "November" => "11", "December" => "12",
          }.freeze

          def date_month_to_num(month)
            return "01" unless month

            MONTHS[month] || month.rjust(2, "0")
          end

          def set_relations(bibdata)
            relations = []

            if rfc.obsoletes && !rfc.obsoletes.to_s.empty?
              rfc.obsoletes.split(", ").each do |ref|
                relations << build_relation("obsoletes", ref.strip)
              end
            end

            if rfc.updates && !rfc.updates.to_s.empty?
              rfc.updates.split(", ").each do |ref|
                relations << build_relation("updates", ref.strip)
              end
            end

            bibdata.relation = relations unless relations.empty?
          end

          def build_relation(type, ref)
            bibitem = ::Relaton::Ietf::ItemBase.new(
              docidentifier: [
                ::Relaton::Bib::Docidentifier.new(
                  type: "IETF",
                  content: ref,
                ),
              ],
            )
            ::Relaton::Ietf::Relation.new(
              type: type,
              bibitem: bibitem,
            )
          end

          def set_ext(bibdata)
            ext = ::Relaton::Ietf::Ext.new

            ext.doctype = ::Relaton::Ietf::Doctype.new(
              content: determine_doctype,
            )
            ext.flavor = "ietf"
            ext.ipr = rfc.ipr if rfc.ipr && !rfc.ipr.to_s.empty?
            if rfc.consensus && !rfc.consensus.to_s.empty?
              ext.consensus = rfc.consensus
            end
            set_ext_attributes(ext)

            front = rfc.front
            if front
              areas = to_array(front.area).map do |a|
                extract_rfc_text(a)
              end.compact
              ext.area = areas unless areas.empty?
            end

            series = to_array(bibdata.series)
            if rfc.category && !rfc.category.to_s.empty?
              series << ::Relaton::Bib::Series.new(
                type: "intended",
                title: [
                  ::Relaton::Bib::Title.new(
                    type: "main",
                    content: rfc.category.to_s,
                  ),
                ],
              )
            end
            if rfc.submission_type && !rfc.submission_type.to_s.empty?
              series << ::Relaton::Bib::Series.new(
                type: "stream",
                title: [
                  ::Relaton::Bib::Title.new(
                    type: "main",
                    content: rfc.submission_type.to_s,
                  ),
                ],
              )
            end
            bibdata.series = series unless series.empty?

            pi = build_pi_settings
            ext.pi = pi if pi

            bibdata.ext = ext
          end

          def set_contributors(bibdata)
            contributors = build_contributors_from_front(rfc.front)
            bibdata.contributor = contributors unless contributors.empty?
          end

          # The v3 root-attribute channel (F5) lives on the Relaton IETF
          # ext model; carry the root attributes into their Relaton
          # fields so the forward leg emits them.
          EXT_ROOT_ATTRS = {
            toc_include: :toc_include,
            toc_depth: :toc_depth,
            sym_refs: :sym_refs,
            sort_refs: :sort_refs,
            index_include: :index_include,
            ipr_extract: :ipr_extract,
          }.freeze

          def set_ext_attributes(ext)
            EXT_ROOT_ATTRS.each do |rfc_attr, ext_attr|
              value = rfc.public_send(rfc_attr)
              next if value.nil? || value.to_s.empty?

              ext.public_send(:"#{ext_attr}=", value.to_s)
            end
          end

          # The workgroup is carried as an organization subdivision of type
          # "workgroup" on the committee contributor (the Relaton IETF shape).
          def set_workgroups(bibdata)
            front = rfc.front
            return unless front

            workgroups = to_array(front.workgroup).map do |w|
              extract_rfc_text(w)
            end.reject { |w| w.nil? || w.empty? }
            return if workgroups.empty?

            org = ::Relaton::Bib::Organization.new(
              name: [::Relaton::Bib::TypedLocalizedString.new(
                content: "Internet Engineering Task Force",
              )],
              abbreviation: ::Relaton::Bib::LocalizedString.new(content: "IETF"),
              subdivision: workgroups.map do |wg|
                ::Relaton::Bib::Subdivision.new(
                  type: "workgroup",
                  name: [::Relaton::Bib::TypedLocalizedString.new(content: wg)],
                )
              end,
            )
            contributor = ::Relaton::Bib::Contributor.new(
              role: [::Relaton::Bib::Contributor::Role.new(
                type: "author",
                description: [::Relaton::Bib::LocalizedMarkedUpString.new(
                  content: "committee",
                )],
              )],
              organization: org,
            )
            bibdata.contributor = to_array(bibdata.contributor) + [contributor]
          end

          def determine_doctype
            doc_name = rfc.doc_name
            if doc_name && doc_name.to_s.start_with?("draft-")
              "internet-draft"
            elsif rfc.number && !rfc.number.to_s.empty?
              "rfc"
            else
              "internet-draft"
            end
          end

          def build_pi_settings
            attrs = {}
            if rfc.toc_include && !rfc.toc_include.to_s.empty?
              attrs[:tocinclude] = rfc.toc_include.to_s
            end
            if rfc.toc_depth && !rfc.toc_depth.to_s.empty?
              attrs[:tocdepth] = rfc.toc_depth.to_s
            end
            if rfc.sym_refs && !rfc.sym_refs.to_s.empty?
              attrs[:symrefs] = rfc.sym_refs.to_s
            end
            if rfc.sort_refs && !rfc.sort_refs.to_s.empty?
              attrs[:sortrefs] = rfc.sort_refs.to_s
            end

            return nil if attrs.empty?

            ::Relaton::Ietf::ProcessingInstructions.new(**attrs)
          end
        end
      end
    end
  end
end
