# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      module ListTransformer

        def transform_unordered_list(ul_node)
          ul = Rfcxml::V3::Ul.new
          ul.anchor = to_ncname(anchor_for(ul_node)) if anchor_for(ul_node)

          apply_list_attributes(ul, ul_node, %i[empty bare spacing indent])
          # the semantic carries bullet suppression as nobullet; the
          # released path renders it as empty (WS3, lists_spec)
          if ul.empty.nil? && ul_node.respond_to?(:nobullet) &&
              ul_node.nobullet.to_s == "true"
            ul.empty = "true"
          end

          to_array(ul_node.listitem || []).each do |item|
            li = transform_list_item(item)
            safe_append(ul, :li, li) if li
          end

          ul
        end

        def transform_ordered_list(ol_node)
          ol = Rfcxml::V3::Ol.new
          ol.anchor = to_ncname(anchor_for(ol_node)) if anchor_for(ol_node)

          ol_type = ol_node.type
          ol.type = map_ol_type(ol_type) if ol_type

          start_val = ol_node.start
          ol.start = start_val.to_s if start_val

          apply_list_attributes(ol, ol_node, %i[spacing indent group])

          to_array(ol_node.listitem || []).each do |item|
            li = transform_list_item(item)
            safe_append(ol, :li, li) if li
          end

          ol
        end

        def apply_list_attributes(target, source, attrs)
          attrs.each do |attr|
            next unless source.class.method_defined?(attr)

            val = source.public_send(attr)
            next if val.nil?

            target.public_send(:"#{attr}=", val.to_s) unless val.to_s.empty?
          end
        end

        # #294: the model attribute for a nested dl is :dl (the old
        # :definition_lists guard was dead), the li's id becomes its
        # anchor, all mapped block children are carried, and children
        # walk in SOURCE order via element_order (the dd fix, extended)
        LI_CHILD_MAP = {
          "p" => :paragraphs,
          "ul" => :unordered_lists,
          "ol" => :ordered_lists,
          "dl" => :dl,
          "sourcecode" => :sourcecode,
          "figure" => :figure,
          "table" => :table,
          "quote" => :quote,
          "formula" => :formula,
          "example" => :example,
          "note" => :note,
        }.freeze

        def transform_list_item(item)
          li = Rfcxml::V3::Li.new
          li.anchor = to_ncname(anchor_for(item)) if anchor_for(item)

          src_order = item.element_order
          if text_inlines?(item)
            if src_order.any? { |e| LI_CHILD_MAP.key?(e.element_tag) }
              append_mixed_li_children(li, item, src_order)
            else
              build_interleaved_content(li, item, src_order)
            end
            return li
          end

          text = item.text
          if text.nil? || (text.is_a?(Array) && text.empty?)
            text = item.content_text
          end
          if text
            text_val = if text.is_a?(Array)
  text.map do |t|
 ls_text(t)
  end.compact.join
else
  ls_text(text)
end
            li.content = [text_val] unless text_val.nil? || text_val.empty?
          end

          if src_order&.any? { |e| !e.text? }
            counters = Hash.new(0)
            src_order.each do |e|
              append_li_block(li, item, e.element_tag, counters) unless e.text?
            end
          else
            LI_CHILD_MAP.each_value do |attr|
              to_array(model_attr(item, attr)).each do |child|
                append_li_results(li, li_child_results(attr, child))
              end
            end
          end

          li_t = li.t
          li_content = li.content
          if li_t.is_a?(Array) && !li_t.empty? && li_content.is_a?(Array) &&
              li_content.all? do |c|
                c.to_s.strip.empty?
              end
            li.content = []
          end

          li
        end

        # RFC v3 li takes either inline content or blocks. In a block
        # item each inline run needs its own t, but the source collections
        # and their indices span the entire item.
        def append_mixed_li_children(li, item, order)
          counters = Hash.new(0)
          runs = order.chunk { |e| LI_CHILD_MAP.key?(e.element_tag) }
          runs.each do |blocks, run|
            if blocks
              run.each do |entry|
                append_li_block(li, item, entry.element_tag, counters)
              end
            else
              append_li_paragraph(li, item, run, counters)
            end
          end
        end

        def append_li_paragraph(li, item, run, counters)
          t = Rfcxml::V3::Text.new
          build_interleaved_content(t, item, run, counters: counters)
          # Indentation between adjacent blocks is not a paragraph.
          visible = t.element_order&.any? do |e|
            !e.text? || !e.text_content.to_s.strip.empty?
          end
          append_ordered(li, :t, t) if visible
        end

        def append_li_block(li, item, tag, counters)
          attr = LI_CHILD_MAP[tag] or return
          child = to_array(model_attr(item, attr))[counters[tag]]
          counters[tag] += 1
          append_li_results(li, li_child_results(attr, child)) if child
        end

        def li_child_results(attr, child)
          case attr
          when :paragraphs then [transform_paragraph(child)]
          when :unordered_lists then [transform_unordered_list(child)]
          when :ordered_lists then [transform_ordered_list(child)]
          when :dl then [transform_definition_list(child)]
          when :sourcecode then [transform_sourcecode(child)]
          when :figure then [transform_figure(child)]
          when :table then [transform_table(child)]
          when :quote then [transform_quote(child)]
          when :formula then Array(transform_formula(child))
          when :example then Array(transform_example(child))
          when :note then li_note_results(child)
          else []
          end
        end

        # v3 li admits no aside: unpack the note's rendering into the
        # li directly (t's carry the NOTE: prefix from transform_note)
        def li_note_results(note_node)
          aside = transform_note(note_node, nil)
          return [] unless aside

          %i[t ul ol dl blockquote].flat_map do |a|
 to_array(aside.public_send(a))
          end
        end

        def append_li_results(li, results)
          results.compact.each do |r|
            append_ordered(li, example_result_tag(r), r)
          end
        end

        def transform_definition_list(dl_node)
          dl = Rfcxml::V3::Dl.new
          dl.anchor = to_ncname(anchor_for(dl_node)) if anchor_for(dl_node)

          apply_list_attributes(dl, dl_node, %i[newline spacing indent])

          dts = dl_node.dt
          dds = dl_node.dd

          dts = [dts] unless dts.is_a?(Array)
          dds = [dds] unless dds.is_a?(Array)

          dts.each_with_index do |dt, i|
            dt_elem = build_dt(dt)

            append_ordered(dl, :dt, dt_elem)

            dd = dds[i]
            next unless dd

            dd_elem = build_dd(dd)

            append_ordered(dl, :dd, dd_elem)
          end

          dl
        end

        def build_dt(dt)
          dt_elem = Rfcxml::V3::Dt.new
          dt_elem.anchor = to_ncname(anchor_for(dt)) if anchor_for(dt)

          src_order = dt.element_order
          if src_order && src_order.any?
            build_dt_interleaved(dt_elem, dt, src_order)
          else
            dt_text = extract_dt_text(dt)
            dt_elem.content = dt_text if dt_text && !dt_text.empty?
          end

          dt_elem
        end

        def build_dt_interleaved(dt_elem, dt_node, src_order)
          content_fragments = []
          counters = Hash.new(0)

          src_order.each do |e|
            if e.text?
              content_fragments << e.text_content
              track_text_order(dt_elem, e.text_content)
            else
              tag = e.element_tag
              idx = counters[tag]
              inline = build_dt_inline(dt_node, tag, idx)
              if inline
                if inline.is_a?(String)
                  content_fragments << inline
                  track_text_order(dt_elem, inline)
                else
                  coll_name = case tag
                              when "xref" then :xref
                              when "eref" then :eref
                              when "strong" then :strong
                              when "em" then :em
                              when "tt" then :tt
                              when "sub" then :sub
                              when "sup" then :sup
                              else nil
                              end
                  if coll_name
                    safe_append(dt_elem, coll_name, inline)
                    track_element_order(dt_elem, coll_name, inline)
                  end
                end
              end
              counters[tag] += 1
            end
          end

          dt_elem.content = content_fragments
        end

        def build_dt_inline(dt_node, tag, idx)
          simple = build_simple_inline(dt_node, tag, idx)
          return simple if simple

          case tag
          when "xref"
            coll = dt_node.xref
            return nil unless coll.is_a?(Array) && coll[idx]

            build_xref(coll[idx])
          when "eref"
            coll = dt_node.eref
            return nil unless coll.is_a?(Array) && coll[idx]

            build_eref_xref(coll[idx])
          # link/stem/br in a dt were omitted outright (#292); v3 dt
          # has no link home, so the link drops to its text/target
          when "link"
            coll = dt_node.respond_to?(:link) ? dt_node.link : nil
            return nil unless coll.is_a?(Array) && coll[idx]

            l = coll[idx]
            text = ls_text(l)
            if (text.nil? || text.empty?) && l.respond_to?(:target)
              text = l.target.to_s
            end
            text && !text.empty? ? text : nil
          when "stem"
            coll = dt_node.respond_to?(:stem) ? dt_node.stem : nil
            return nil unless coll.is_a?(Array) && coll[idx]

            build_stem_text(coll[idx])
          when "br"
            "\n"
          else
            nil
          end
        end

        def extract_dt_text(dt)
          content = dt.content
          if content.is_a?(Array)
            text = content.join
            return text unless text.strip.empty?
          end

          ps = dt.p
          if ps.is_a?(Array) && !ps.empty?
            return ps.map { |p| ls_text(p) }.compact.join
          end

          ls_text(dt).to_s
        end

        def build_dd(dd)
          dd_elem = Rfcxml::V3::Dd.new

          dd_id = to_ncname(dd.id)
          dd_elem.anchor = dd_id if dd_id

          src_order = dd.element_order
          if src_order && src_order.any?
            build_dd_ordered(dd_elem, dd, src_order)
          elsif (ids = dd_semx_order(dd)).any?
            build_dd_semx_ordered(dd_elem, dd, ids)
          else
            build_dd_unordered(dd_elem, dd)
          end

          dd_elem
        end

        # tag => [source_attr, target_attr]
        DD_CHILD_MAP = {
          "p"           => [:p,           :t],
          "ul"          => [:ul,          :ul],
          "ol"          => [:ol,          :ol],
          "dl"          => [:dl,          :dl],
          "sourcecode"  => [:sourcecode,  :sourcecode],
          "table"       => [:table,       :table],
        }.freeze

        # WS5 (rfc6350): appends must be ORDER-TRACKED — safe_append
        # puts children into separate per-tag collections and
        # serialisation then follows the model's schema order, which
        # displaced a dd's leading paragraph after its nested dl (the
        # "Special notes" entries). Same OrderTracker treatment as
        # table rows (th/td interleave).
        def build_dd_ordered(dd_elem, dd, src_order)
          counters = Hash.new(0)

          src_order.each do |e|
            if e.text?
              text = e.text_content
              next if text.nil? || text.strip.empty?

              dd_elem.content = to_array(dd_elem.content)
              dd_elem.content << text
              track_text_order(dd_elem, text)
              next
            end

            tag = e.element_tag
            idx = counters[tag]
            counters[tag] += 1

            if tag == "figure"
              build_dd_figure_at(dd_elem, dd, idx, ordered: true)
            else
              mapping = DD_CHILD_MAP[tag]
              if mapping
                build_dd_child(dd_elem, dd, idx, *mapping,
                               ordered: true)
              end
            end
          end
        end

        def dd_semx_order(dd)
          idx = @options[:child_order]
          return [] unless idx.is_a?(Hash)

          Array(idx[dd.id.to_s])
        end

        # Build the dd children in the order recovered from the authored
        # XML: each child is located by its id across the mapped source
        # collections, transformed, and order-tracked, so serialization
        # emits the source interleaving (p, dl, p ...) without needing
        # parse-time element_order.
        def build_dd_semx_ordered(dd_elem, dd, ids)
          candidates = {}
          DD_CHILD_MAP.each do |_tag, (src_attr, target_attr)|
            to_array(dd.public_send(src_attr)).each do |child|
              cid = child_semx_id(child)
              if cid && !candidates.key?(cid)
                candidates[cid] =
                  [src_attr, target_attr, child]
              end
            end
          end
          to_array(dd.figure).each do |fig|
            cid = child_semx_id(fig)
            if cid && !candidates.key?(cid)
              candidates[cid] =
                [:figure, :figure, fig]
            end
          end

          ids.each do |cid|
            entry = candidates.delete(cid)
            next unless entry

            src_attr, target_attr, child = entry
            result = if src_attr == :figure
              transform_figure(child)
            else
              dispatch_dd_child_transform(src_attr, child)
            end
            next unless result

            append_ordered(dd_elem, target_attr, result)
          end

          candidates.each_value do |src_attr, target_attr, child|
            result = if src_attr == :figure
              transform_figure(child)
            else
              dispatch_dd_child_transform(src_attr, child)
            end
            safe_append(dd_elem, target_attr, result) if result
          end
        end

        def child_semx_id(child)
          if child.respond_to?(:semx_id) && child.semx_id
            return child.semx_id.to_s
          end
          return child.id.to_s if child.respond_to?(:id) && child.id

          nil
        end

        def build_dd_unordered(dd_elem, dd)
          ps = dd.p
          if ps.is_a?(Array)
            ps.each do |p|
              t = transform_paragraph(p)
              safe_append(dd_elem, :t, t) if t
            end
          end

          DD_CHILD_MAP.each do |_tag, (src_attr, target_attr)|
            # paragraphs are owned by the dedicated dd.p block above;
            # dispatching them here appended every paragraph twice
            next if src_attr == :p

            to_array(dd.public_send(src_attr)).each do |child|
              result = dispatch_dd_child_transform(src_attr, child)
              safe_append(dd_elem, target_attr, result) if result
            end
          end

          to_array(dd.figure).each do |fig|
            f = transform_figure(fig)
            if f.is_a?(Rfcxml::V3::Figure)
              safe_append(dd_elem, :figure, f)
            elsif f.is_a?(Rfcxml::V3::Sourcecode)
              safe_append(dd_elem, :sourcecode, f)
            end
          end
        end

        def build_dd_child(dd_elem, dd, idx, src_attr, target_attr,
                           ordered: false)
          items = to_array(dd.public_send(src_attr))
          return unless items[idx]

          result = dispatch_dd_child_transform(src_attr, items[idx])
          return unless result

          if ordered
            append_ordered(dd_elem, target_attr, result)
          else
            safe_append(dd_elem, target_attr, result)
          end
        end

        def dispatch_dd_child_transform(src_attr, child)
          case src_attr
          when :p then transform_paragraph(child)
          when :ul then transform_unordered_list(child)
          when :ol then transform_ordered_list(child)
          when :dl then transform_definition_list(child)
          when :sourcecode then transform_sourcecode(child)
          when :table then transform_table(child)
          end
        end

        def build_dd_figure_at(dd_elem, dd, idx, ordered: false)
          figs = to_array(dd.figure)
          return unless figs[idx]

          f = transform_figure(figs[idx])
          attr = if f.is_a?(Rfcxml::V3::Figure) then :figure
                 elsif f.is_a?(Rfcxml::V3::Sourcecode) then :sourcecode
                 end
          return unless attr

          if ordered
            append_ordered(dd_elem, attr, f)
          else
            safe_append(dd_elem, attr, f)
          end
        end

        def map_ol_type(type)
          case type.to_s
          when "arabic" then "1"
          when "roman", "lowerroman" then "i"
          when "alphabet", "loweralpha" then "a"
          when "upperroman", "roman_upper" then "I"
          when "upperalphabet", "upperalpha", "alphabet_upper" then "A"
          # xml2rfc-v2 heritage format strings ("R%d", "--%d--") are
          # legal v3 ol/@type values expanded by xml2rfc itself;
          # collapsing them to "1" destroyed the author's numbering
          # (F3 companion — the released leg preserves them)
          when /%/ then type.to_s
          else "1"
          end
        end
      end
    end
  end
end
