# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      # Forward transformer: Metanorma XML → RFC XML v3
      class IetfToRfcV3
        autoload :MetadataTransformer,
                 "metanorma/ietf/transformer/metadata_transformer"
        autoload :FrontTransformer,
                 "metanorma/ietf/transformer/front_transformer"
        autoload :SectionTransformer,
                 "metanorma/ietf/transformer/section_transformer"
        autoload :BlockTransformer,
                 "metanorma/ietf/transformer/block_transformer"
        autoload :InlineTransformer,
                 "metanorma/ietf/transformer/inline_transformer"
        autoload :ListTransformer, "metanorma/ietf/transformer/list_transformer"
        autoload :TableTransformer,
                 "metanorma/ietf/transformer/table_transformer"
        autoload :FigureTransformer,
                 "metanorma/ietf/transformer/figure_transformer"
        autoload :TermTransformer, "metanorma/ietf/transformer/term_transformer"
        autoload :ReferenceTransformer,
                 "metanorma/ietf/transformer/reference_transformer"
        autoload :AnnotationTransformer,
                 "metanorma/ietf/transformer/annotation_transformer"
        autoload :CleanupTransformer,
                 "metanorma/ietf/transformer/cleanup_transformer"
        autoload :ValidationTransformer,
                 "metanorma/ietf/transformer/validation_transformer"

        include Base
        include MetadataTransformer
        include FrontTransformer
        include SectionTransformer
        include BlockTransformer
        include InlineTransformer
        include ListTransformer
        include TableTransformer
        include FigureTransformer
        include TermTransformer
        include ReferenceTransformer
        include AnnotationTransformer
        include CleanupTransformer
        include ValidationTransformer

        attr_reader :doc, :options, :xrefs, :rfc

        def initialize(doc, options = {})
          @doc = doc
          @options = options
          @xrefs = {}
          @footnote_counter = 0
          @seen_footnotes = {}
          @collected_footnotes = {}
          @image_counter = 0
          @queued_images = []
        end

        def transform
          rfc = Rfcxml::V3::Rfc.new
          set_rfc_attributes(rfc)
          rfc.link = build_links
          rfc.front = build_front
          rfc.middle = build_middle
          rfc.back = build_back
          cleanup(rfc)
          @rfc = rfc
        end


        def bibdata
          @bibdata ||= doc.bibdata || NullObjects::NullBibdata.new
        end

        def doctype
          @doctype ||= begin
            ext = bibdata.ext
            return "internet-draft" unless ext

            entries = to_array(ext.doctype)
            entry = entries.find do |d|
              d.respond_to?(:content) && !d.content.to_s.empty?
            end || entries.first
            value = if entry.respond_to?(:content)
                      entry.content
                    elsif entry.respond_to?(:type)
                      entry.type
                    else
                      entry
                    end
            value.nil? || value.to_s.empty? ? "internet-draft" : value.to_s
          end
        end

        def rfc?
          doctype.to_s.casecmp?("rfc")
        end

        def internet_draft?
          doctype == "internet-draft"
        end

        def lang
          langs = bibdata.language
          return "en" unless langs.is_a?(Array) && !langs.empty?

          l = langs.first
          val = l.respond_to?(:value) ? l.value : l
          val = val.is_a?(Array) ? val.join : val.to_s
          val.empty? ? "en" : val
        end

        def main_title
          titles = bibdata.title
          return "" unless titles

          titles = [titles] unless titles.is_a?(Array)
          titles = titles.compact
          main = titles.find { |t| t.type == "main" }
          main ||= titles.first
          return "" unless main

          ls_text(main)
        end

        def abbrev_title
          titles = bibdata.title
          return nil unless titles

          titles = [titles] unless titles.is_a?(Array)
          titles = titles.compact
          abbr = titles.find { |t| t.type == "abbrev" }
          return nil unless abbr

          ls_text(abbr)
        end

        # explicitly authored ascii title (title type="ascii"),
        # preferred over transliteration (WS3, metadata_spec)
        def ascii_title
          titles = to_array(bibdata.title).compact
          asc = titles.find { |t| t.type == "ascii" }
          asc && ls_text(asc)
        end

        def docnumber
          dn = bibdata.docnumber
          if dn && !dn.to_s.empty?
            # legacy/mmark docnumbers: rfc-8341 / rfc-2313.md (#298)
            return dn.to_s.strip.sub(/^rfc-/, "").sub(/\.[a-z0-9]+$/i, "")
          end

          ids = bibdata.docidentifier
          return nil unless ids

          ids = [ids] unless ids.is_a?(Array)
          ids = ids.compact
          id = ids.find { |d| d.type == "IETF" }
          id ||= ids.first
          return ls_text(id) if id && !ls_text(id).to_s.empty?

          nil
        end

        def escape_xml_text(str)
          str.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
        end

        # Delegate to OrderTracker for all order operations
        def append_ordered(target, attr, value)
          OrderTracker.append_ordered(target, attr, value)
        end

        def safe_append(obj, attr_name, item)
          unless obj.respond_to?(attr_name)
            warn "IETF: #{obj.class} has no #{attr_name} collection; " \
                 "dropping element"
            return
          end
          coll = obj.public_send(attr_name)
          unless coll.is_a?(Array)
            obj.public_send(:"#{attr_name}=", [])
            coll = obj.public_send(attr_name)
          end
          coll << item
        end

        def track_text_order(target, text)
          OrderTracker.track_text(target, text)
        end

        def track_element_order(target, attr, value)
          OrderTracker.track_element(target, attr)
        end

        def build_order_entry_for(target, tag)
          Lutaml::Xml::Element.new("Element", tag.to_s, node_type: :element)
        end

        SIMPLE_INLINE_TAGS = %w[em strong tt sub sup].freeze

        # Text content INCLUDING descendant elements' text, in source
        # order. ls_text returns only a node's own string runs, so a
        # caller that flattens to it drops child-element text outright
        # (#292); this is the text-at-minimum fallback for carriers
        # with no inline home (labels, dropped inlines).
        def flatten_inline_text(node)
          return nil unless node

          order = node.respond_to?(:element_order) ? node.element_order : nil
          if order&.any?
            joined = flatten_ordered_text(node, order)
            # the order walk can come up empty when this vintage
            # carries the text runs outside the element order (the
            # pipeline's lutaml config changes the shape) - fall back
            # to the node's own text (#292/#296)
            return joined unless joined.gsub(/[[:space:] ]/, "").empty?
          end
          ls_text(node)
        end

        def flatten_ordered_text(node, order)
          counters = Hash.new(0)
          order.map do |e|
            if e.text?
              e.text_content.to_s
            else
              tag = e.element_tag
              idx = counters[tag]
              counters[tag] += 1
              child = node.respond_to?(tag) &&
                to_array(node.public_send(tag))[idx]
              child ? flatten_inline_text(child).to_s : ""
            end
          end.join
        end

        # Build a v3 <name> carrying the node's inline children in
        # source order — v3 name admits the full inline set, so titles
        # and captions keep their markup instead of losing child
        # content to ls_text flattening (#292)
        def build_inline_name(name_node)
          return nil unless name_node

          name = Rfcxml::V3::Name.new
          order = name_node.respond_to?(:element_order) ?
            name_node.element_order : nil
          if order&.any?
            build_interleaved_content(name, name_node, order)
          else
            # no element_order (raw-semantic parses): own text plus
            # any mapped inline children - ls_text alone dropped them
            # (#292 figure-caption xref)
            text = ls_text(name_node)
            name.content = [text] if text && !text.empty?
            build_nested_inline(name, name_node)
          end
          text_empty = to_array(name.content).join.strip.empty?
          has_inlines = %i[bcp14 cref em eref iref relref strong sub
                           sup tt xref].any? do |t|
            to_array(name.public_send(t)).any?
          end
          return nil if text_empty && !has_inlines

          name
        end

        def build_simple_inline(node, tag, idx)
          return nil unless SIMPLE_INLINE_TAGS.include?(tag)

          coll = node.public_send(tag)
          return nil unless coll.is_a?(Array) && coll[idx]

          build_simple_inline_model(coll[idx], tag)
        end

        SIMPLE_INLINE_CLASSES = {
          "em" => "Em", "strong" => "Strong", "tt" => "Tt",
          "sub" => "Sub", "sup" => "Sup"
        }.freeze

        def build_simple_inline_model(model, tag)
          elem = Rfcxml::V3.const_get(SIMPLE_INLINE_CLASSES[tag]).new
          # mixed content (<em>alpha <strong>beta</strong> gamma</em>):
          # the text-XOR-children shape dropped the children whenever
          # own text was non-empty (#292) — interleave in source order
          order = model.respond_to?(:element_order) ? model.element_order : nil
          if order&.any? { |e| !e.text? } &&
              order.any? { |e| e.text? && !e.text_content.to_s.strip.empty? }
            return build_mixed_simple_inline(elem, model, order)
          end

          val = ls_text(model)
          if val && !val.empty?
            elem.content = [val]
          elsif !build_nested_inline(elem, model)
            # nested inline (em > strong, tt > link): the own-text is
            # empty and the content lives in child elements. What the
            # nested walk cannot recover is parse-ghosted on this
            # vintage's inline element models (EmRawElement drops a
            # nested <strong> outright — 0.2.9 ledger); an empty
            # element is noise, so it is suppressed (WS3, cleanup_spec)
            return nil
          end
          # a child can be recovered yet itself be empty (its text
          # ghosted a level deeper) — a bare element is still noise
          has_child = SIMPLE_INLINE_TAGS.any? do |t|
            next false unless elem.respond_to?(t)

            to_array(elem.public_send(t)).any?
          end
          return nil if !has_child &&
            to_array(elem.content).all? { |c| c.to_s.strip.empty? }

          elem
        end

        def build_mixed_simple_inline(elem, model, order)
          fragments = []
          counters = Hash.new(0)
          built_children = 0
          order.each do |e|
            if e.text?
              fragments << e.text_content.to_s
              track_text_order(elem, e.text_content.to_s)
              next
            end
            tag = e.element_tag
            idx = counters[tag]
            counters[tag] += 1
            child = model.respond_to?(tag) &&
              to_array(model.public_send(tag))[idx]
            next unless child

            if SIMPLE_INLINE_TAGS.include?(tag) && elem.respond_to?(tag)
              built = build_simple_inline_model(child, tag)
              next unless built

              safe_append(elem, tag.to_sym, built)
              track_element_order(elem, tag.to_sym, built)
              built_children += 1
            else
              # no v3 home in this container (strong inside em, link
              # inside em): keep the child's text - structure is
              # unrepresentable, content is not (#292)
              text = flatten_inline_text(child)
              if text && !text.empty?
                fragments << text
                track_text_order(elem, text)
              end
            end
          end
          # Parse-ghosted children can leave the walk with no
          # recoverable content (own text empty, children dropped) —
          # an empty element is noise, so it is suppressed, the same
          # rule the own-text-only path applies (WS3, cleanup_spec).
          return nil if built_children.zero? &&
            fragments.all? { |f| f.to_s.strip.empty? }

          elem.content = fragments
          elem
        end

        # returns true if any nested content was recovered
        def build_nested_inline(elem, model)
          added = false
          SIMPLE_INLINE_TAGS.each do |t|
            next unless model.respond_to?(t)

            to_array(model.public_send(t)).each do |child|
              built = build_simple_inline_model(child, t)
              next unless built

              safe_append(elem, t.to_sym, built)
              added = true
            end
          end
          added |= append_nested_link_text(elem, model)
          added
        end

        def append_nested_link_text(elem, model)
          added = false
          links = model.respond_to?(:link) ? to_array(model.link) : []
          # the rendering of a nested link survives on the semx
          # accessor of this vintage's inline models (fmt-link) —
          # consume it where the semantic link itself is ghosted
          # (WS3, cleanup_spec: <tt><link target="B"/></tt>). This
          # is NOT the xref-smoothing fmt exception but the other
          # sanctioned class (qa-plan policy 2026-07-31): content
          # recovery for a parse ghost, self-retiring — the
          # semantic links branch above takes over the moment the
          # model maps them
          if links.empty? && model.respond_to?(:semx)
            to_array(model.semx).each do |s|
              links += to_array(model_attr(s, :fmt_link))
            end
          end
          links.each do |l|
            # a bare link renders as its target text (N4)
            text = ls_text(l)
            if (text.nil? || text.empty?) && l.respond_to?(:target)
              text = l.target.to_s
            end
            next if text.nil? || text.empty?

            elem.content = to_array(elem.content) + [text]
            added = true
          end
          added
        end

        # The authored initials of a Relaton full name: the formatted-initials
        # element, else the per-forename initial, else the legacy initials
        # collection.
        def person_initials(person_name)
          %i[formatted_initials initials].each do |attr|
            vals = to_array(model_attr(person_name, attr)).map do |i|
              ls_text(i).to_s.strip
            end.reject(&:empty?)
            return vals unless vals.empty?
          end
          legacy = legacy_person_initials(person_name)
          return [legacy] if legacy
          to_array(model_attr(person_name, :forename)).filter_map do |f|
            init = model_attr(f, :initial)
            init.nil? || init.to_s.strip.empty? ? nil : init.to_s.strip
          end
        end

        # The legacy <initial>/<initials> elements on a person name are not
        # mapped by the Relaton full-name model; matched by the name values.
        def legacy_person_initials(person_name)
          return nil unless doc.respond_to?(:recovered_rfc_attributes)

          list = to_array(doc.recovered_rfc_attributes["person_initials"])
          return nil if list.empty?

          complete = ls_text(model_attr(person_name, :completename)) ||
            ls_text(model_attr(person_name, :complete_name))
          surname = ls_text(person_name.surname)
          forenames = to_array(person_name.forename).map do |f|
            ls_text(f).to_s.strip
          end.reject(&:empty?).join(" ")
          match = list.find do |p|
            (p["completename"].to_s != "" &&
              p["completename"] == complete.to_s) ||
              (p["surname"].to_s != "" && p["surname"] == surname.to_s &&
                (p["forename"].to_s.empty? || p["forename"] == forenames))
          end
          match && match["initials"]
        end

        def populate_author_name(author, person_name)
          return unless person_name

          surname = ls_text(person_name.surname)
          complete = ls_text(model_attr(person_name, :completename)) ||
            ls_text(model_attr(person_name, :complete_name))

          if surname
            author.surname = surname
            ascii_surname = Transliteration.transliterate(surname)
            author.ascii_surname = ascii_surname unless ascii_surname == surname

            forenames = person_name.forename
            if forenames.is_a?(Array) && !forenames.empty?
              parts = forenames.map do |f|
                ls_text(f).to_s.strip
              end.reject(&:empty?)
              if parts.any?
                # authored initials win over forename-derived ("B. X."
                # must not collapse to "B.", #298)
                authored = person_initials(person_name)
                author.initials = if authored.any?
                                    authored.join(" ")
                                  else
                                    parts.map do |p|
                                      "#{p.chars.first}."
                                    end.join(" ")
                                  end
                ascii_init = Transliteration.transliterate(author.initials)
                unless ascii_init == author.initials
                  author.ascii_initials = ascii_init
                end
                first_name = parts.first
                author.fullname = complete || "#{first_name} #{surname}"
                ascii_first = Transliteration.transliterate(first_name)
                ascii_full = "#{ascii_first} #{ascii_surname}"
                unless ascii_full == author.fullname
                  author.ascii_fullname = ascii_full
                end
              end
            else
              initials_raw = person_initials(person_name)
              # <formatted-initials> is a parse ghost on the pinned
              # model (fixed upstream in metanorma-document 0.5.1);
              # derive initials from the completename meanwhile —
              # without an initials attribute xml2rfc re-parses the
              # fullname and breaks particle surnames:
              # "D. van Gulik" -> "Gulik, D. V." (F10)
              if initials_raw.empty? && complete && !complete.empty?
                given = complete.sub(/\s*#{Regexp.escape(surname)}\s*\z/,
                                     "").strip
                unless given.empty? || given == complete
                  initials_raw = given.split(/\s+/)
                    .map { |w| w.end_with?(".") ? w : "#{w.chars.first}." }
                end
              end
              if initials_raw.any?
                author.initials = initials_raw.join(" ")
                ascii_init = Transliteration.transliterate(author.initials)
                unless ascii_init == author.initials
                  author.ascii_initials = ascii_init
                end
              end
              if complete && !complete.empty?
                author.fullname = complete
                ascii_full = Transliteration.transliterate(complete)
                author.ascii_fullname = ascii_full unless ascii_full == complete
              end
            end
          elsif complete
            author.fullname = complete
            ascii = Transliteration.transliterate(complete)
            author.ascii_fullname = ascii unless ascii == complete
          end
        end

        def build_organization(org_node)
          build_rfc_organization(org_node)
        end

        def get_paragraphs(node)
          if node.is_a?(Metanorma::Document::Components::Blocks::NoteBlock)
            c = node.content
            return c.is_a?(Array) ? c : []
          end

          if node.is_a?(Metanorma::Document::Components::Lists::DdElement) ||
             node.is_a?(Metanorma::Document::Components::Tables::TableCell)
            ps = node.p
            return ps.is_a?(Array) ? ps : []
          end

          # respond_to? guards (WS3): carrier names vary by model vintage
          paras = node.respond_to?(:paragraphs) ? node.paragraphs : nil
          return paras if paras.is_a?(Array)

          ps = node.respond_to?(:p) ? node.p : nil
          return ps if ps.is_a?(Array) && !ps.empty?

          c = node.respond_to?(:content) ? node.content : nil
          if c.is_a?(Array)
            return c.select do |item|
              item.is_a?(Metanorma::Document::Components::Paragraphs::ParagraphBlock)
            end
          end

          []
        end
      end
    end
  end
end
