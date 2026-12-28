# frozen_string_literal: true

require "metanorma/document"
require "metanorma-standoc"

require "rfcxml"
require "htmlentities"
require "moxml"

module Metanorma
  module Ietf
    module Transformer
      autoload :Base, "metanorma/ietf/transformer/base"
      autoload :Transliteration, "metanorma/ietf/transformer/transliteration"
      autoload :NullObjects, "metanorma/ietf/transformer/null_objects"
      autoload :OrderTracker, "metanorma/ietf/transformer/order_tracker"
      autoload :IetfToRfcV3, "metanorma/ietf/transformer/ietf_to_rfc_v3"
      autoload :ModelValidation, "metanorma/ietf/transformer/model_validation"
      autoload :RfcV3ToIetf, "metanorma/ietf/transformer/rfc_v3_to_ietf"

      class Error < StandardError; end

      # Transform between Metanorma XML and RFC XML v3.
      #
      # @param xml_string [String] input XML
      # @param direction [Symbol] :forward (MN→RFC) or :reverse (RFC→MN)
      # @param options [Hash] transformation options
      # @return [String] transformed XML string
      def self.convert(xml_string, direction: :forward, **options)
        case direction
        when :forward
          convert_forward(xml_string, options)
        when :reverse
          convert_reverse(xml_string, options)
        else
          raise Error,
                "Unknown direction: #{direction}. Use :forward or :reverse"
        end
      end

      # Forward: Metanorma XML → RFC XML v3. The pipeline's first stage
      # is the genuine shared presentation converter (architecture B,
      # #233): Semantic XML → IsoDoc::Ietf::PresentationXMLConvert →
      # from_xml → transform. ON by default; presentation: false skips
      # it (input already presented, or presentation-free debugging).
      # Reverse-produced MN XML re-presents like any other semantic
      # input — settled by probe evidence 2026-07-24, see qa-plan.
      def self.convert_forward(xml_string, options = {})
        semantic_xml = xml_string
        if options.fetch(:presentation, true)
          xml_string = presentation(xml_string, options)
        end
        doc = parse_semantic(xml_string)
        # authored formattedrefs live only in the PRE-presentation
        # semantic XML — the shared bibrender replaces them when a
        # title coexists (#301 item 6); recover them per bibitem id
        recover_formattedrefs(doc, semantic_xml)
        recover_loose_bibitems(doc, semantic_xml)
        options = options.merge(child_order: dd_child_order_index(semantic_xml))
        options = options.merge(row_orders: row_order_index(semantic_xml))
        transformer = IetfToRfcV3.new(doc, options)
        rfc = transformer.transform
        xml = rfc.to_xml(pretty: true, declaration: true, encoding: "utf-8")
        xml = escape_bare_ampersands(xml)
        xml = u_cleanup(xml)

        if options[:validate]
          validator = RfcValidate.new
          fatal = validator.content_validate(rfc, doc)
          validator.content_warnings(rfc)
          fatal.empty? or
            raise Error, "FATAL ERRORS:\n\n#{fatal.join("\n\n")}"
          transformer.validate_rfc_xml(xml)
            .each { |e| warn "RFC XML: #{e}" }
        end

        xml
      end

      # Text carrying literal HTML entity references ("&para;",
      # "&mdash;") is serialised with the ampersand UNESCAPED,
      # producing unparseable RFC XML (F2; the model stack emits some
      # mixed-content text raw). Escapes every "&" that does not
      # already start a predefined XML entity or a character
      # reference, leaving CDATA sections untouched. Must run before
      # u_cleanup, whose XML parse chokes on the bare entities.
      def self.escape_bare_ampersands(xml)
        xml.split(/(<!\[CDATA\[.*?\]\]>)/m).map do |part|
          next part if part.start_with?("<![CDATA[")

          part.gsub(/&(?!(?:amp|lt|gt|apos|quot|#\d+|#x\h+);)/, "&amp;")
        end.join
      end

      # Text-run parents whose non-ASCII content the released path
      # wraps in <u> (RfcConvert#u_cleanup)
      UNICODE_WRAP_PARENTS = %w(t blockquote li dd preamble td th
                                annotation).freeze

      # RFC XML declares non-ASCII characters with <u>, which xml2rfc
      # renders as "x (NAME, U+XXXX)"; the released path wraps
      # U+0080..U+FFFF in the same text-run parents (N11).
      def self.u_cleanup(xml)
        doc = Moxml.parse(xml, strict: false)
        coder = HTMLEntities.new
        doc.traverse do |n|
          n.text? or next
          UNICODE_WRAP_PARENTS.include?(n.parent&.name) or next
          /[\u0080-\uffff]/.match?(n.text) or next
          n.replace(coder.encode(n.text, :basic)
            .gsub(/[\u0080-\uffff]/, "<u>\\0</u>"))
        end
        doc.to_xml(encoding: "utf-8", expand_empty: false)
      end

      # Semantic XML → presentation XML via the shared converter
      # (lazy-required: the reverse path does not need isodoc)
      def self.presentation(xml_string, options = {})
        require "isodoc/ietf/presentation_xml_convert"
        IsoDoc::Ietf::PresentationXMLConvert
          .new(language: options[:language] || "en",
               script: options[:script] || "Latn")
          .convert("presentation", xml_string, true)
      end

      # Metanorma XML string → document model. Strips only the
      # Metanorma default namespace: a blanket strip also denamespaces
      # embedded MathML/SVG, whose models then parse empty (campaign
      # finding N13).
      def self.parse_semantic(xml_string)
        stripped = xml_string
          .gsub(%r{\sxmlns="https?://www\.metanorma\.org/ns/[^"]*"}, "")
        root = Metanorma::IetfDocument::Root.from_xml(stripped)
        recover_rfc_attributes(root, stripped)
        root
      end

      # The author's (or standoc's) formattedref is the FULL rendered
      # citation and wins over a co-present fetched title (#301 item
      # 6, adjudicated 2026-08-11: released #279 precedence). The
      # presentation stage's shared bibrender REPLACES a formattedref
      # whenever a title coexists (isodoc refs.rb bibrender_item), so
      # the authored text must be captured from the semantic XML
      # before presentation runs. Keyed by NCName-normalised bibitem
      # id, consumed by the reference transformer; text-at-minimum
      # (inline markup flattens).
      # The semantic model does not carry per-dd child order (element_order
      # is nil for list models), so the dd build recovers the source
      # interleaving straight from the authored XML: for every dd, the
      # ordered ids of its child elements.
      def self.dd_child_order_index(semantic_xml)
        doc = Moxml.parse(semantic_xml, strict: false)
        index = {}
        doc.xpath("//*[local-name() = 'dd']").each do |dd|
          did = dd["id"]
          next unless did && !did.empty?

          ids = dd.element_children.filter_map { |c| c["id"] }
          index[did] = ids if ids.any?
        end
        index
      rescue StandardError
        {}
      end

      # Table rows carry no element_order for mixed th/td rows either;
      # recover each row's cell-tag sequence keyed by the table id and
      # the section (thead/tbody/tfoot), in source order.
      def self.row_order_index(semantic_xml)
        doc = Moxml.parse(semantic_xml, strict: false)
        index = {}
        doc.xpath("//*[local-name() = 'table']").each do |table|
          tid = table["id"]
          next unless tid && !tid.empty?

          sections = {}
          { "thead" => "thead", "tbody" => "tbody",
            "tfoot" => "tfoot" }.each do |key, tag|
            sec = table.element_children.find { |c| c.name == tag }
            next unless sec

            rows = sec.element_children.select { |c| c.name == "tr" }
            seqs = rows.map do |tr|
              tr.element_children.map(&:name).select do |n|
                %w[th td].include?(n)
              end
            end
            sections[key] = seqs if seqs.any?
          end
          index[tid] = sections if sections.any?
        end
        index
      rescue StandardError
        {}
      end

      def self.recover_formattedrefs(root, semantic_xml)
        doc = Moxml.parse(
          semantic_xml.gsub(%r{\sxmlns="https?://www\.metanorma\.org/ns/[^"]*"},
                            ""),
          strict: false,
        )
        frs = {}
        doc.xpath("//bibitem/formattedref").each do |fr|
          bib = fr.parent
          key = ncname_key(bib["anchor"] || bib["id"]) or next
          # bare <link> children carry their URL as the target, not
          # text — splice it in, or the captured citation loses the
          # URL inside its literal angle brackets (#267)
          dup = fr.dup
          dup.xpath(".//link").each do |l|
            l.replace(l["target"].to_s) if l["target"]
          end
          text = dup.text.to_s.strip
          frs[key] = text unless text.empty?
        end
        root.define_singleton_method(:recovered_formattedrefs) { frs }

        recover_bibitem_sources(root, doc)
      end

      # [%bibitem] sections at the body level: the presentation step
      # consumes them into bare sections, so recover their raw XML from
      # the PRE-presentation semantic document for the section
      # transformer to render (title + contributor names).
      def self.recover_loose_bibitems(root, semantic_xml)
        doc = Moxml.parse(semantic_xml, strict: false, noblanks: true)
        loose = {}
        loose_bibitem_xpath =
          '//*[local-name()="bibitem" and not(ancestor::*' \
          '[local-name()="bibliography" or local-name()="references"])]'
        doc.xpath(loose_bibitem_xpath).each do |bib|
          next if bib.ancestors("bibitem").any?

          key = ncname_key(bib["anchor"] || bib["id"]) or next
          loose[key] = bib.dup.to_xml
        end
        root.define_singleton_method(:recovered_loose_bibitems) { loose }
      end

      def self.ncname_key(key)
        return nil if key.nil? || key.to_s.strip.empty?

        key = key.to_s.strip
        key = "_" + key unless key.match?(/\A[a-zA-Z_]/)
        key.gsub(/[^a-zA-Z0-9._\-]/, "_")
      end

      # Raw PRE-presentation bibitem XML per element id/anchor: the
      # clean relaton data (before the presentation bibrender rewrites
      # content) that the relaton-bib v3 exporter consumes
      # (relaton-bib#125 — the reference back-end the transformer
      # prefers over its internal field-by-field renderer).
      # Preprocessing OURS by adjudication 2026-08-12: the
      # metanorma/metanorma-ordinal display identifiers the toolchain
      # itself injects are stripped before export.
      def self.recover_bibitem_sources(root, doc)
        bibs = {}
        doc.xpath("//bibliography//bibitem | //references/bibitem")
          .each do |bib|
          next if bib.ancestors("bibitem").any?

          key = ncname_key(bib["anchor"] || bib["id"]) or next
          clean = bib.dup
          clean.xpath(".//docidentifier[@type='metanorma' or " \
                      "@type='metanorma-ordinal']").each(&:remove)
          bibs[key] = clean.to_xml
        end
        root.define_singleton_method(:recovered_bibitem_sources) { bibs }
      end

      # bibdata/ext symRefs|tocInclude|sortRefs — the v3 <rfc> ROOT
      # ATTRIBUTE channel the released path reads (section.rb) — are
      # parse ghosts on the model (0.2.9 and 0.5.1 alike; upstream
      # ticket). xml2rfc v3 ignores the <?rfc?> PI channel, so without
      # the root attributes the author's toc/symrefs settings are
      # silently overridden by xml2rfc defaults (F5). Recovered here
      # from the raw XML as a side-channel on the root object;
      # self-retiring — remove once the model maps them.
      def self.recover_rfc_attributes(root, stripped_xml)
        doc = Moxml.parse(stripped_xml, strict: false)
        vals = {}
        %w[symRefs tocInclude sortRefs showOnFrontPage tocDepth
           indexInclude iprExtract].each do |k|
          v = doc.at("//bibdata/ext/#{k}")&.text
          vals[k] = v if v && !v.empty?
        end
        # The legacy draft shape carries the workgroup in
        # <bibdata>/<ext>/<editorialgroup>; the Relaton IETF model carries it
        # as a workgroup subdivision of the committee contributor. Recovered
        # from the raw XML for documents still in the old shape.
        wgs = doc.xpath("//bibdata/ext/editorialgroup/workgroup | " \
                        "//bibdata/ext/editorial-group/workgroup")
          .map { |n| n.text.to_s.strip }.reject(&:empty?)
        vals["editorialgroup"] = wgs unless wgs.empty?

        # The legacy <initial>/<initials> elements on a person name and the
        # bare-text <keyword> (no <vocab>/<taxon>) are not mapped by the
        # Relaton models; recovered from the raw XML so documents in the
        # pre-Relaton shapes keep their values.
        people = doc.xpath("//bibdata/contributor/person/name").filter_map do |n|
          ini = n.at("./initial | ./initials")
          next unless ini && !ini.text.to_s.strip.empty?

          {
            "completename" => n.at("./completename")&.text.to_s.strip,
            "forename" => n.xpath("./forename").map { |f| f.text.to_s.strip }
              .join(" "),
            "surname" => n.at("./surname")&.text.to_s.strip,
            "initials" => ini.text.to_s.strip,
          }
        end
        vals["person_initials"] = people unless people.empty?
        bare_keywords = doc.xpath("//bibdata/keyword[not(vocab) and " \
                                  "not(taxon) and not(vocabid)]")
          .map { |n| n.text.to_s.strip }.reject(&:empty?)
        vals["bare_keywords"] = bare_keywords unless bare_keywords.empty?
        root.define_singleton_method(:recovered_rfc_attributes) { vals }

        # per-element ghosts (#299, #301): the IETF converter emits
        # @numbered (the model maps only @unnumbered) and @removeInRFC
        # (unmapped), and bibitem@hidden is unmapped outright; collect
        # them per element id/anchor for the section and reference
        # transformers
        secs = {}
        doc.xpath("//*[@numbered] | //*[@removeInRFC] | " \
                  "//bibitem[@hidden]").each do |n|
          key = n["anchor"] || n["id"] or next
          # normalised exactly as Base#to_ncname normalises anchors
          key = key.to_s.strip
          key = "_" + key unless key.match?(/\A[a-zA-Z_]/)
          key = key.gsub(/[^a-zA-Z0-9._\-]/, "_")
          entry = (secs[key] ||= {})
          entry["numbered"] = n["numbered"] if n["numbered"]
          entry["removeInRFC"] = n["removeInRFC"] if n["removeInRFC"]
          entry["hidden"] = n["hidden"] if n["hidden"]
        end
        root.define_singleton_method(:recovered_section_attrs) { secs }
      end

      # Reader for the processor's document-model output leg (#233
      # architecture B): the presentation stage runs first, then the
      # model parse with the narrow namespace strip. Declared as the
      # :rfc reader in Processor#document_transformers with
      # strip_default_namespace left OFF — metanorma-core's own strip
      # is blanket and would reintroduce N13 on this path.
      module PresentationReader
        def self.from_xml(xml_string)
          Transformer.parse_semantic(Transformer.presentation(xml_string))
        end
      end

      # Reverse: RFC XML v3 → Metanorma XML
      def self.convert_reverse(xml_string, options = {})
        rfc = Rfcxml::V3::Rfc.from_xml(xml_string)
        transformer = RfcV3ToIetf::Transformer.new(rfc, options)
        root = transformer.transform
        root.to_xml
      end
    end
  end
end
