# frozen_string_literal: true

require "cgi"
require "relaton/bib"

module Metanorma
  module Ietf
    module Transformer
      module ReferenceTransformer

        # A clause that carries <references> children renders as a
        # back-matter references GROUP — <references> with a name and
        # nested <references> — since RFC XML v3 admits references
        # only in <back> (WS3, section_spec; the released path makes
        # the same relocation)
        def transform_references_group(clause_node)
          group = Rfcxml::V3::References.new
          if anchor_for(clause_node)
            group.anchor = to_ncname(anchor_for(clause_node))
          end

          title = model_attr(clause_node, :title)
          if title
            name = Rfcxml::V3::Name.new
            name_text = ls_text(title)
            name.content = [name_text] if name_text && !name_text.empty?
            group.name = name unless name.content.nil? || name.content.empty?
          end

          to_array(model_attr(clause_node, :references)).each do |refs|
            child = transform_references_section(refs)
            safe_append(group, :references, child) if child
          end

          sub = model_attr(clause_node, :clause) ||
            model_attr(clause_node, :subsection)
          to_array(sub).each do |c|
            next unless clause_has_references?(c)

            child = transform_references_group(c)
            safe_append(group, :references, child) if child
          end

          group
        end

        def clause_has_references?(clause_node)
          !to_array(model_attr(clause_node, :references)).empty? ||
            to_array(model_attr(clause_node, :clause) ||
                     model_attr(clause_node, :subsection))
              .any? { |c| clause_has_references?(c) }
        end

        def transform_references_section(refs_node)
          references = Rfcxml::V3::References.new
          if anchor_for(refs_node)
            references.anchor = to_ncname(anchor_for(refs_node))
          end

          title = refs_node.title
          if title
            name = Rfcxml::V3::Name.new
            name_text = ls_text(title)
            name.content = [name_text] if name_text && !name_text.empty?
            unless name.content.nil? || name.content.empty?
              references.name = name
            end
          end

          src_order = refs_node.element_order
          bibitems = to_array(refs_node.references)
          bibitem_queue = bibitems.dup

          passthroughs = to_array(refs_node.passthrough)
          pass_queue = passthroughs.dup

          if src_order && src_order.any?
            src_order.each do |e|
              next if e.text?

              case e.element_tag
              when "passthrough"
                pass_model = pass_queue.shift
                if pass_model
                  raw_ref = extract_passthrough_reference(pass_model)
                end
                safe_append(references, :reference, raw_ref) if raw_ref
              when "bibitem"
                bib = bibitem_queue.shift
                # hidden bibitems are excluded here too (#301: the
                # check lived only in the no-order fallback branch,
                # and the ordered branch is the one 0.2.9 takes)
                next if hidden_bibitem?(bib)

                append_reference(references, transform_bibitem(bib))
              end
            end
          else
            pass_queue.each do |pass_model|
              raw_ref = extract_passthrough_reference(pass_model)
              safe_append(references, :reference, raw_ref) if raw_ref
            end
            bibitem_queue.each do |bibitem|
              next unless bibitem
              next if hidden_bibitem?(bibitem)

              append_reference(references, transform_bibitem(bibitem))
            end
          end

          references
        end

        # a group bibitem transforms to Referencegroup, which must
        # ride its own collection — appended under :reference, the
        # Reference serialisation rules get applied to it and crash
        def append_reference(references, ref)
          return unless ref

          attr = if ref.is_a?(Rfcxml::V3::Referencegroup)
                   :referencegroup
                 else
                   :reference
                 end
          safe_append(references, attr, ref)
        end

        def hidden_bibitem?(bibitem)
          return false unless bibitem

          hidden = model_attr(bibitem, :hidden)
          # bibitem@hidden is parse-ghosted on the 0.2.9 model; the F5
          # side-channel recovers it per element id (#301)
          if hidden.nil? && doc.respond_to?(:recovered_section_attrs)
            key = anchor_for(bibitem)
            key = key && to_ncname(key)
            hidden = key && doc.recovered_section_attrs[key]&.fetch("hidden",
                                                                    nil)
          end
          hidden == "true" || hidden == true
        end

        def extract_passthrough_reference(pass_model)
          content = pass_model.content
          return nil if content.nil? || content.strip.empty?

          content = CGI.unescapeHTML(content)

          begin
            ref = Rfcxml::V3::Reference.from_xml(content)
            return ref if ref
          rescue StandardError
            nil
          end

          nil
        end

        def transform_bibitem(bibitem)
          return nil unless bibitem

          return transform_referencegroup(bibitem) if reference_group?(bibitem)

          if formattedref_bibitem?(bibitem)
            return transform_formattedref_bibitem(bibitem)
          end

          # the relaton-bib v3 exporter is the preferred reference
          # back-end (relaton-bib#125, adopted 2026-08-13); the
          # internal field-by-field renderer below remains the
          # fallback for presentation-free runs, source-less bibitems
          # and exporter errors
          exported = export_reference_v3(bibitem)
          return exported if exported

          ref = Rfcxml::V3::Reference.new

          ref.anchor = bibitem_anchor(bibitem)

          target = extract_bibitem_target(bibitem)
          ref.target = target if target && !target.empty?

          ref.front = build_bibitem_front(bibitem)
          build_bibitem_backmatter(ref, bibitem)

          ref
        end

        # metanorma-ietf#307: the front-matter assembly phase of the
        # field-by-field renderer.
        def build_bibitem_front(bibitem)
          front = Rfcxml::V3::Front.new

          title = extract_bibitem_title(bibitem)
          if title && !title.empty?
            t = Rfcxml::V3::Title.new
            t.content = [title]
            front.title = t
          end

          authors = extract_bibitem_authors(bibitem)
          # RFC XML requires at least one author per reference front; the
          # released path completes author-less references with a
          # placeholder in front_cleanup (campaign finding N3, the
          # schema-required fallback). Same completion at build time here.
          if authors.nil? || authors.empty?
            placeholder = Rfcxml::V3::Author.new
            placeholder.surname = "Unknown"
            authors = [placeholder]
          end
          front.author = authors

          date = extract_bibitem_date(bibitem)
          front.date = date if date

          keywords = extract_bibitem_keywords(bibitem)
          front.keyword = keywords unless keywords.empty?

          abstract = extract_bibitem_abstract(bibitem)
          front.abstract = abstract if abstract

          front
        end

        # metanorma-ietf#307: the back-matter assembly phase of the
        # field-by-field renderer.
        def build_bibitem_backmatter(ref, bibitem)
          stream = extract_bibitem_stream(bibitem)
          ref.stream = stream if stream

          refcontent_text = extract_bibitem_refcontent(bibitem)
          if refcontent_text && !refcontent_text.empty?
            rc = Rfcxml::V3::Refcontent.new
            rc.content = [refcontent_text]
            safe_append(ref, :refcontent, rc)
          end

          series_infos = extract_bibitem_series_info(bibitem)
          series_infos.each { |si| safe_append(ref, :series_info, si) }

          annotation_text = extract_bibitem_annotation(bibitem)
          if annotation_text && !annotation_text.empty?
            ann = Rfcxml::V3::Annotation.new
            ann.content = annotation_text
            safe_append(ref, :annotation, ann)
          end
        end

        # bibitem → Rfcxml::V3::Reference via the relaton-bib v3
        # exporter, fed the PRE-presentation semantic bibitem XML
        # (Transformer.recover_bibitem_sources, ordinal identifiers
        # already stripped). Returns nil — falling back to the
        # internal renderer — when no source XML was captured
        # (presentation-free runs), when export raises, or when
        # disabled via options[:reference_export] = false.
        def export_reference_v3(bibitem)
          return nil if options[:reference_export] == false
          return nil unless doc.respond_to?(:recovered_bibitem_sources)

          raw = nil
          [model_attr(bibitem, :anchor), model_attr(bibitem, :id)]
            .each do |k|
            next if k.nil? || k.to_s.strip.empty?

            raw = doc.recovered_bibitem_sources[to_ncname(k)] and break
          end
          return nil unless raw

          require "relaton/bib"
          item = Relaton::Bib::Item.from_xml(raw)
          ref = Relaton::Bib::Converter::BibXml
            .from_item(item, v3: true, anchor: bibitem_anchor(bibitem))
          graft_internal_extras(ref, bibitem)
          ref
        rescue StandardError => e
          warn "IETF: v3 reference export failed for " \
               "#{bibitem_anchor(bibitem)} (#{e.class}: #{e.message}); " \
               "using the internal renderer"
          nil
        end

        # corrections OURS on top of the export: bibitem-note
        # annotations (the exporter's no-annotation rule covers
        # document asides, but the released path also rendered
        # bibitem notes), and suppression of the empty <date/> it
        # emits for unparseable dates ("--", under preparation)
        def graft_internal_extras(ref, bibitem)
          return unless ref.is_a?(Rfcxml::V3::Reference)

          ann = extract_bibitem_annotation(bibitem)
          if ann && !ann.empty? && to_array(ref.annotation).empty?
            a = Rfcxml::V3::Annotation.new
            a.content = ann
            safe_append(ref, :annotation, a)
          end

          d = ref.front&.date
          if d && d.year.nil? && d.month.nil? && d.day.nil?
            ref.front.date = nil
          end
        end

        # relation type="includes" is the ONLY constituent carrier the
        # model has — the former :constituent probes were dead guards
        # (#301); re-add a branch only if a model vintage grows one
        def reference_group?(bibitem)
          return false unless bibitem

          included_bibitems(bibitem).any?
        end

        # <relation type="includes"> is how a referencegroup carries
        # its constituents (STD umbrella + member RFCs); the model
        # parses each as a full nested bibitem (WS3 ref_spec — the
        # constituent-accessor branch below never fires on this
        # vintage)
        def included_bibitems(bibitem)
          to_array(model_attr(bibitem, :relation))
            .select { |r| r && r.type == "includes" }
            .filter_map { |r| model_attr(r, :bibitem) }
        end

        def transform_referencegroup(bibitem)
          group = Rfcxml::V3::Referencegroup.new
          group.anchor = bibitem_anchor(bibitem)

          target = extract_bibitem_target(bibitem)
          group.target = target if target && !target.empty?

          # constituents are complete bibitems: render each through
          # the full reference pipeline (front, date, abstract,
          # keywords, seriesInfo, stream), as the released path does;
          # their anchors fall out of bibitem_anchor's IETF-docid
          # fallback ("RFC 5730" -> RFC5730)
          included_bibitems(bibitem).each do |constituent|
            ref = transform_bibitem(constituent)
            safe_append(group, :reference, ref) if ref
          end

          group
        end

        # a structured title wins when one co-exists with a
        # formattedref (metanorma-ietf#375, superseding the #301 item 6
        # adjudication per the owner's 2026-11-25 direction): the
        # released renderers (v2.5.1 through the 1.15.x-era 3.7.0) all
        # emitted the clean structured title, and xml2rfc renders
        # authors, date and series from the other elements — splicing
        # the full citation into <title> duplicates them. The
        # formattedref is the title only for title-less bibitems;
        # bibitems with NEITHER also route here, for the docid fallback.
        def formattedref_bibitem?(bibitem)
          return false unless bibitem

          title = extract_bibitem_title(bibitem)
          title.nil? || title.empty?
        end

        # the authored formattedref captured from the PRE-presentation
        # semantic XML (Transformer.recover_formattedrefs — the shared
        # bibrender replaces it in presentation whenever a title
        # coexists)
        def recovered_formattedref_for(bibitem)
          return nil unless bibitem &&
            doc.respond_to?(:recovered_formattedrefs)

          [model_attr(bibitem, :anchor), model_attr(bibitem, :id)]
            .each do |k|
            next if k.nil? || k.to_s.strip.empty?

            hit = doc.recovered_formattedrefs[to_ncname(k)]
            return hit if hit
          end
          nil
        end

        def transform_formattedref_bibitem(bibitem)
          ref = Rfcxml::V3::Reference.new
          ref.anchor = bibitem_anchor(bibitem)

          target = extract_bibitem_target(bibitem)
          ref.target = target if target && !target.empty?

          front = Rfcxml::V3::Front.new

          # The authored formattedref wins over whatever the model now
          # carries: the presentation bibrender REPLACES formatted_ref
          # with the fetched title when one co-exists (#301 item 6), so
          # the model attribute is not the authored citation on the
          # current stack — the pre-presentation capture is.
          title_text = recovered_formattedref_for(bibitem)
          title_text = nil if title_text&.strip&.empty?
          formatted = bibitem.formattedref
          title_text ||= formatted ? mixed_text(formatted) : nil
          title_text = nil if title_text&.strip&.empty?
          # No formattedref either: fall back to the authoritative
          # docidentifier. RFC XML requires front/title, and leaving
          # it unset serialises the model's DEFAULT empty element as
          # `<title> </title>` — rendered by xml2rfc as a bare `""`
          # (F9). The released leg renders the docid as the quoted
          # title; the refcontent emission below suppresses the echo.
          title_text ||= extract_bibitem_refcontent(bibitem)
          if title_text && !title_text.empty?
            t = Rfcxml::V3::Title.new
            t.content = [title_text]
            front.title = t
          end

          authors = extract_bibitem_authors(bibitem)
          if authors.nil? || authors.empty?
            author = Rfcxml::V3::Author.new
            author.surname = "Unknown"
            front.author = [author]
          else
            front.author = authors
          end

          date = extract_bibitem_date(bibitem)
          front.date = date if date

          ref.front = front

          series_infos = extract_bibitem_series_info(bibitem)
          series_infos.each { |si| safe_append(ref, :series_info, si) }

          stream = extract_bibitem_stream(bibitem)
          ref.stream = stream if stream

          refcontent_text = extract_bibitem_refcontent(bibitem)
          # suppressed when it merely echoes the docid-derived title
          # fallback above (F9)
          if refcontent_text && !refcontent_text.empty? &&
              refcontent_text != title_text
            rc = Rfcxml::V3::Refcontent.new
            rc.content = [refcontent_text]
            safe_append(ref, :refcontent, rc)
          end

          annotation_text = extract_bibitem_annotation(bibitem)
          if annotation_text && !annotation_text.empty?
            ann = Rfcxml::V3::Annotation.new
            ann.content = annotation_text
            safe_append(ref, :annotation, ann)
          end

          ref
        end

        def bibitem_anchor(bibitem)
          return nil unless bibitem

          # The document-level citation anchor rides the metanorma-document
          # ReferenceItem model; a relation's nested bibitem is Relaton's
          # own ItemData and has no anchor accessor.
          if (bibitem.is_a?(Metanorma::Document::ReferenceItemData) ||
              bibitem.is_a?(Metanorma::Document::ReferenceItem)) &&
              !bibitem.anchor.to_s.empty?
            return bibitem.anchor
          end

          # B-4: the presentation layer's id provision makes the bibitem
          # id the canonical anchor, while it rewrites docidentifier
          # CONTENT into display forms (a bare type name once the semx
          # wrapping is dropped) — so a non-GUID id outranks the
          # docidentifier fallbacks, which remain only for un-enriched
          # semantic input whose ids are GUIDs.
          id = bibitem.id
          return to_ncname(id) if id && !id.to_s.empty? &&
            !id.to_s.start_with?("_")

          ids = to_array(bibitem.docidentifier)
          ietf_id = ids.find { |d| d.type == "IETF" }
          if ietf_id
            text = id_content(ietf_id)
            return text.gsub(/\s/, "") if text && !text.empty?
          end

          rfc_anchor = ids.find { |d| d.type == "rfc-anchor" }
          return id_content(rfc_anchor) if rfc_anchor

          to_ncname(id) if id
        end

        # Only uri[@type="src"] becomes the reference target
        # (released-path parity, WS3 ref: untyped/RDF/xml URIs are
        # bibliographic metadata, not citation targets — the old path
        # emits no target for ISO712/ref11)
        def extract_bibitem_target(bibitem)
          uris = to_array(bibitem.source)

          # the released path accepted src OR HTML-typed uris (#301)
          src = uris.find { |u| u.type == "src" } ||
            uris.find { |u| u.type == "HTML" }
          return nil unless src

          text = u_content(src)
          text && !text.empty? ? text : nil
        end

        # Prefer the compound type="main" title (N10: taking the first
        # title truncated ISO-style multi-part titles to their intro
        # part); fall back to the first title present.
        def extract_bibitem_title(bibitem)
          titles = to_array(bibitem.title)
          main = titles.find do |t|
            t.respond_to?(:type) && t.type == "main"
          end
          title = main || titles.first
          text = title ? ls_text(title) : nil
          # a whitespace-only title (relaton fetch with no title data)
          # must count as absent: it defeated formattedref_only? and
          # rendered as an empty quoted title `""` (F9) — blanking it
          # routes the bibitem to the docid/formattedref fallback
          text = text&.strip
          text&.empty? ? nil : text
        end

        # the released renderer's allowed-role set beyond
        # author/editor (#301): a translator-only bibitem rendered its
        # translator, not <author surname="Unknown"/>
        FALLBACK_CONTRIBUTOR_ROLES =
          %w[performer adapter translator publisher distributor
             authorizer].freeze

        def extract_bibitem_authors(bibitem)
          authors = []
          fallbacks = []
          to_array(bibitem.contributor).each do |contrib|
            next unless contrib.role

            roles = to_array(contrib.role)
            role_type = roles.first&.type

            org = contrib.organization
            person = contrib.person

            author = build_bibitem_author(person, org)
            next unless author

            case role_type
            when "author", "editor"
              authors << author
            when *FALLBACK_CONTRIBUTOR_ROLES
              fallbacks << author
            end
          end

          authors.empty? ? fallbacks : authors
        end

        def build_bibitem_author(person, org)
          author = Rfcxml::V3::Author.new
          populate_author_name(author, person&.name)
          author.organization = build_organization(org) if org
          author
        end

        def extract_bibitem_date(bibitem)
          dates = to_array(bibitem.date)

          # released cascade (#301): published → issued → circulated →
          # first non-accessed; published-only lost issued-only dates
          pub = %w[published issued circulated]
            .filter_map { |t| dates.find { |d| d.type == t } }.first
          pub ||= dates.find { |d| d.type != "accessed" }
          return nil unless pub

          date = Rfcxml::V3::Date.new
          on = pub.respond_to?(:at) ? pub.at : pub.on
          from = pub.respond_to?(:from) ? pub.from : nil
          if on
            on_str = date_value_to_str(on, bibitem)
            parse_date_into(date, on_str)
          elsif from
            # a from/to range renders its start year, as the released
            # path does (WS3 ref: <from>2013</from><to>2014</to> →
            # year="2013")
            parse_date_into(date, date_value_to_str(from, bibitem))
          elsif pub.text && !pub.text.empty?
            parse_date_into(date, pub.text)
          end
          # an unparseable value ("--", under-preparation dates) sets
          # no fields; suppress the empty <date/> rather than emit it
          return nil unless date.year || date.month || date.day

          date
        end

        def date_value_to_str(val, _bibitem = nil)
          return val if val.is_a?(String)
          return val.to_s if val.is_a?(Relaton::Bib::StringDate::Value)
          return val.content.to_s if val.content
          return val.text.to_s if val.text

          if val.is_a?(Date) || val.is_a?(Time)
            val.strftime("%Y-%m-%d")
          else
            val.to_s
          end
        end

        def extract_bibitem_abstract(bibitem)
          abstracts = to_array(bibitem.abstract)
          return nil if abstracts.empty?

          abs = abstracts.first
          texts = structured_abstract_paragraphs(abs)
          texts = marked_up_abstract_paragraphs(abs) if texts.empty?
          if texts.empty?
            text = abstract_plain_text(abs)
            texts = [text] unless text.nil? || text.empty?
          end
          return nil if texts.empty?

          abstract = Rfcxml::V3::Abstract.new
          texts.each do |text|
            t = Rfcxml::V3::Text.new
            t.content = [text]
            safe_append(abstract, :t, t)
          end
          abstract
        end

        # A structured abstract carries p children (FormattedString#p).
        def structured_abstract_paragraphs(abs)
          return [] unless abs.respond_to?(:p)

          to_array(abs.p).filter_map { |p| ls_text(p) }
            .reject { |t| t.strip.empty? }
        end

        # Relaton's Abstract carries its sanitized markup as a string; the
        # inline-content view reads the block elements (p) back.
        def marked_up_abstract_paragraphs(abs)
          return [] unless abs.is_a?(Relaton::Bib::Abstract)

          nodes = abs.inline_content.nodes
          blocks = nodes.grep(Relaton::Bib::InlineContent::P)
          return [] if blocks.empty?

          blocks.filter_map do |p|
            text = inline_nodes_text(p.inline_content.nodes).strip
            text.empty? ? nil : text
          end
        end

        def abstract_plain_text(abs)
          if abs.is_a?(Relaton::Bib::Abstract)
            text = inline_nodes_text(abs.inline_content.nodes).strip
            return text unless text.empty?
          end

          ls_text(abs).to_s.strip
        end

        # Identifier types that never render as refcontent: the
        # IETF family rides seriesInfo and the anchor, DOI rides
        # seriesInfo, metanorma/metanorma-ordinal are display
        # artefacts (B-5). Released-path parity (WS3 ref): RFC
        # references carry no refcontent at all.
        # ISBN/ISSN/URN joined the exclusions (#301): the released
        # exclusion list suppressed them and the single-pick rewrite
        # had started emitting them
        NON_REFCONTENT_TYPES =
          %w[IETF Internet-Draft rfc-anchor DOI
             metanorma metanorma-ordinal ISBN ISSN URN].freeze

        def extract_bibitem_refcontent(bibitem)
          ids = to_array(bibitem.docidentifier)

          # ALL eligible identifiers joined (#301): the released path
          # rendered "ISO 2002, IEEE 802.2002", not a single pick
          eligible = ids.select do |d|
            d.type && !NON_REFCONTENT_TYPES.include?(d.type) &&
              (!d.respond_to?(:scope) || d.scope.to_s != "biblio-tag")
          end
          # WS2 A-3: a TYPELESS docidentifier is a citation label
          # ("Grail"), not a citation — the released path renders
          # refcontent only from authoritative identifiers. It
          # surfaces only in the 81f7bc1 orphan fallback, where the
          # reference has no other visible text.
          if eligible.empty? && !bibitem_has_visible_text?(bibitem)
            eligible = ids.select do |d|
              d.type != "metanorma-ordinal" &&
                (!d.respond_to?(:scope) || d.scope.to_s != "biblio-tag")
            end
          end

          texts = eligible.filter_map do |id|
            text = id_content(id)
            # a display-rewritten identifier whose content collapsed
            # to its own type name carries no information
            next if text.nil? || text.empty? || text == id.type
            # WS2 A-3: an identifier that merely echoes the reference
            # anchor ("…, ZELLER." / "…, Grail." for GRAIL) is noise,
            # not a citation — unless the reference has no other
            # visible text (the 81f7bc1 orphan fallback)
            next if text.casecmp?(bibitem_anchor(bibitem).to_s) &&
              bibitem_has_visible_text?(bibitem)

            text
          end.uniq

          texts.empty? ? nil : texts.join(", ")
        end

        def bibitem_has_visible_text?(bibitem)
          return true if to_array(bibitem.title).any? do |t|
            !ls_text(t).to_s.strip.empty?
          end

          fr = bibitem.formattedref
          fr && !ls_text(fr).to_s.strip.empty?
        end

        # A pure data mapping: DOI rides a docidentifier; the structural
        # series entries (RFC, BCP, STD, Internet-Draft, …) map series
        # title → name and series number → value. The previous
        # IETF-docidentifier inference emitted a junk "IETF" series and
        # dropped BCP entirely (campaign finding N9, structural half) —
        # and without seriesInfo name="RFC", xml2rfc cannot build hrefs
        # for sectioned xrefs and refuses output.
        def extract_bibitem_series_info(bibitem)
          infos = []

          to_array(bibitem.docidentifier).each do |d|
            next unless d.type == "DOI"

            si = Rfcxml::V3::SeriesInfo.new
            si.name = "DOI"
            si.value = id_content(d)
            infos << si if si.value && !si.value.empty?
          end

          to_array(bibitem.series).each do |s|
            type = s.respond_to?(:type) ? s.type.to_s : ""
            next if %w[stream intended].include?(type)

            number = s.respond_to?(:number) ? s.number : nil
            next if number.nil? || number.to_s.empty?

            name = series_title_text(s)
            next if name.empty?

            si = Rfcxml::V3::SeriesInfo.new
            si.name = name
            si.value = number.to_s
            infos << si
          end

          # an IETF-family identifier ("RFC 2119", "BCP 14", "STD 69")
          # is a series entry, not refcontent: the released path
          # derives seriesInfo from it when no explicit series carries
          # the same name (WS3 ref, ref11: docid-only "RFC 10" →
          # seriesInfo RFC 10) — and without name="RFC", xml2rfc
          # cannot build hrefs for sectioned xrefs (N9)
          to_array(bibitem.docidentifier).each do |d|
            next unless d.type == "IETF"

            m = id_content(d).to_s.match(/\A(RFC|BCP|STD|FYI)\s+(\S+)\z/i)
            next unless m

            name = m[1].upcase
            next if infos.any? { |si| si.name == name }

            si = Rfcxml::V3::SeriesInfo.new
            si.name = name
            si.value = m[2]
            infos << si
          end

          infos
        end

        # series type="stream" → <stream>, normalised to the xml2rfc
        # enumeration; unknown streams are omitted rather than emitted
        # verbatim, which was xml2rfc-fatal (#270)
        STREAMS = { "ietf" => "IETF", "iab" => "IAB", "irtf" => "IRTF",
                    "independent" => "independent" }.freeze

        def extract_bibitem_stream(bibitem)
          s = to_array(model_attr(bibitem, :series))
            .find { |x| x.respond_to?(:type) && x.type == "stream" }
          return nil unless s

          STREAMS[series_title_text(s).downcase]
        end

        def extract_bibitem_keywords(bibitem)
          to_array(model_attr(bibitem, :keyword)).filter_map do |k|
            text = ls_text(model_attr(k, :vocab))
            text = ls_text(k) if text.nil? || text.empty?
            next if text.nil? || text.empty?

            kw = Rfcxml::V3::Keyword.new
            kw.content = text
            kw
          end
        end

        def series_title_text(series)
          # Relaton's Series maps its title as a collection of Title
          # models; read each to text rather than joining the models.
          titles = to_array(series.respond_to?(:title) ? series.title : nil)
          return "" if titles.empty?

          titles.filter_map do |title|
            text = ls_text(title).to_s.strip
            text.empty? ? nil : text
          end.join(" ")
        end

        def extract_bibitem_annotation(bibitem)
          return nil unless bibitem

          texts = to_array(bibitem.note).filter_map { |n| annotation_text(n) }
          return nil if texts.empty?

          texts.join(" ")
        end

        # A Relaton Note stores its content as sanitized markup (a
        # block-bearing note wraps its paragraphs in <p>); read the
        # inline-content view and flatten it to the text runs.
        def annotation_text(note)
          text = if note.is_a?(Relaton::Bib::Note)
                   inline_nodes_text(note.inline_content.nodes)
                 else
                   ls_text(note)
                 end
          text = text.to_s.strip
          text.empty? ? nil : text
        end

        def inline_nodes_text(nodes)
          nodes.map do |node|
            node.is_a?(String) ? node : inline_nodes_text(node.inline_content.nodes)
          end.join
        end

        def u_content(typed_uri)
          return nil unless typed_uri
          return typed_uri.content if typed_uri.content

          ls_text(typed_uri)
        end

        def id_content(doc_id)
          return nil unless doc_id
          return doc_id.content if doc_id.content

          ls_text(doc_id)
        end

      end
    end
  end
end
